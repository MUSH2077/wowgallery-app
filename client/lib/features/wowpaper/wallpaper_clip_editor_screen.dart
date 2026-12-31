import '../../core/haptics.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:video_player/video_player.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import '../../shared/widgets/wow_toast.dart';
import '../media_editor/editor_configs.dart';
import '../media_editor/editor_filters.dart';
import 'wallpaper_framing_preview.dart';
import 'wallpaper_queue_state.dart';

enum _EditorTab { framing, style, timing }

/// Layer-2 studio editor dedicated to wallpaper-specific design for a single
/// timeline clip: safe-area guides (lock/home screen), framing & tilt, backdrop
/// blur, dimming, transition, duration/trim & playback speed, plus a direct
/// bridge to the existing `pro_image_editor` engine for deep pixel editing.
class WallpaperClipEditorScreen extends StatefulWidget {
  const WallpaperClipEditorScreen({
    super.key,
    required this.clip,
    this.onReplaceMedia,
  });

  final WallpaperClip clip;

  /// Invoked when the user finishes an advanced edit in the bridged image editor.
  /// Should persist the rendered image bytes and return the refreshed clip.
  final Future<WallpaperClip?> Function(Uint8List pngBytes)? onReplaceMedia;

  static Future<WallpaperClip?> open(
    BuildContext context, {
    required WallpaperClip clip,
    Future<WallpaperClip?> Function(Uint8List pngBytes)? onReplaceMedia,
  }) => Navigator.of(context).push<WallpaperClip>(
    wowBidirectionalRoute<WallpaperClip>(
      reducedMotion: MediaQuery.disableAnimationsOf(context),
      builder: (_) =>
          WallpaperClipEditorScreen(clip: clip, onReplaceMedia: onReplaceMedia),
    ),
  );

  @override
  State<WallpaperClipEditorScreen> createState() =>
      _WallpaperClipEditorScreenState();
}

class _WallpaperClipEditorScreenState extends State<WallpaperClipEditorScreen> {
  late WallpaperClip _draft = widget.clip;
  _EditorTab _tab = _EditorTab.framing;
  WallpaperGuideMode _guide = WallpaperGuideMode.lockScreen;
  VideoPlayerController? _video;
  bool _videoReady = false;
  bool _videoFailed = false;
  bool _playing = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_draft.video && _draft.path != null) {
      unawaited(_initVideo(_draft.path!));
    }
  }

  Future<void> _initVideo(String path) async {
    final controller = VideoPlayerController.file(File(path));
    _video = controller;
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(_draft.muted ? 0 : 1);
      await controller.setPlaybackSpeed(_draft.playbackSpeed);
      await controller.seekTo(Duration(milliseconds: _draft.start));
      controller.addListener(_onVideoTick);
      setState(() => _videoReady = true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _videoFailed = true;
          _videoReady = false;
        });
      }
    }
  }

  void _onVideoTick() {
    final controller = _video;
    if (controller == null || !_playing) return;
    final ms = controller.value.position.inMilliseconds;
    if (ms >= _draft.end || controller.value.isCompleted) {
      unawaited(controller.seekTo(Duration(milliseconds: _draft.start)));
    }
  }

  Future<void> _toggleVideo() async {
    final controller = _video;
    if (controller == null || !_videoReady) return;
    if (_playing) {
      await controller.pause();
      if (mounted) setState(() => _playing = false);
    } else {
      final pos = controller.value.position.inMilliseconds;
      if (pos < _draft.start || pos >= _draft.end) {
        await controller.seekTo(Duration(milliseconds: _draft.start));
      }
      await controller.setPlaybackSpeed(_draft.playbackSpeed);
      await controller.play();
      if (mounted) setState(() => _playing = true);
    }
  }

  @override
  void dispose() {
    final controller = _video;
    _video = null;
    if (controller != null) {
      controller.removeListener(_onVideoTick);
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  void _resetFraming() {
    WowHaptics.lightImpact();
    setState(() {
      _draft = _draft.copyWith(
        scale: 1.0,
        offsetX: 0.0,
        offsetY: 0.0,
        rotationDeg: 0.0,
        flipHorizontal: false,
        fitMode: 'cover',
      );
    });
  }

  void _resetEffects() {
    WowHaptics.lightImpact();
    setState(() {
      _draft = _draft.copyWith(
        dim: 0.0,
        blur: 0.0,
        exposure: 0.0,
        contrast: 1.0,
        saturation: 1.0,
        warmth: 0.0,
        tint: 0.0,
        hue: 0.0,
        vignette: 0.0,
        invertColors: false,
      );
    });
  }

  Future<void> _openProImageBridge() async {
    final path = _draft.path;
    final replace = widget.onReplaceMedia;
    if (_busy || _draft.video || path == null || replace == null) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final aspectRatio = phoneWallpaperAspectRatio(context);
    final bytes = await Navigator.of(context).push<Uint8List>(
      wowBidirectionalRoute<Uint8List>(
        reducedMotion: reduceMotion,
        builder: (_) => _WallpaperProImageBridgeScreen(
          filePath: path,
          wallpaperAspectRatio: aspectRatio,
        ),
      ),
    );
    if (bytes == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final updated = await replace(bytes);
      if (updated != null && mounted) {
        setState(() {
          _draft = updated.copyWith(
            dim: _draft.dim,
            blurBackdrop: _draft.blurBackdrop,
            transition: _draft.transition,
            start: _draft.start,
            end: _draft.end,
          );
        });
      }
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hWallpaperQueueUnavailable'),
          tone: WowToastTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final canProEdit =
        !_draft.video && _draft.path != null && widget.onReplaceMedia != null;

    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: Text(ht('hWallpaperQueueEditClip')),
        actions: [
          if (canProEdit)
            IconButton(
              tooltip: ht('hWallpaperEditorProEdit'),
              onPressed: _busy ? null : _openProImageBridge,
              icon: const Icon(Icons.auto_fix_high_rounded),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: FilledButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(_draft),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              child: Text(ht('hSave44')),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // Safe-area guide switcher strip
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SegmentedButton<WallpaperGuideMode>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: theme.textTheme.labelMedium,
                    ),
                    segments: [
                      ButtonSegment(
                        value: WallpaperGuideMode.none,
                        label: Text(ht('hWallpaperEditorGuideNone')),
                      ),
                      ButtonSegment(
                        value: WallpaperGuideMode.lockScreen,
                        label: Text(ht('hWallpaperEditorGuideLock')),
                      ),
                      ButtonSegment(
                        value: WallpaperGuideMode.homeScreen,
                        label: Text(ht('hWallpaperEditorGuideHome')),
                      ),
                    ],
                    selected: {_guide},
                    onSelectionChanged: (next) =>
                        setState(() => _guide = next.first),
                  ),
                ],
              ),
            ),
            // Large interactive phone-aspect-ratio preview box
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: WowDesignTokens.space16,
                  vertical: WowDesignTokens.space4,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    WallpaperFramingPreview(
                      clip: _draft,
                      videoController: _video,
                      videoReady: _videoReady,
                      failed: _videoFailed,
                      enabled: !_busy,
                      guide: _guide,
                      onFramingChanged: (f) => setState(() {
                        _draft = _draft.copyWith(
                          scale: f.scale,
                          offsetX: f.offsetX,
                          offsetY: f.offsetY,
                        );
                      }),
                      onFramingCommit: (f) => setState(() {
                        _draft = _draft.copyWith(
                          scale: f.scale,
                          offsetX: f.offsetX,
                          offsetY: f.offsetY,
                        );
                      }),
                    ),
                    if (_draft.video && _videoReady)
                      Positioned(
                        bottom: 12,
                        child: Material(
                          color: const Color(0xB8000000),
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: IconButton(
                            onPressed: _toggleVideo,
                            color: Colors.white,
                            icon: Icon(
                              _playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                          ),
                        ),
                      ),
                    if (_busy) const Center(child: CircularProgressIndicator()),
                  ],
                ),
              ),
            ),
            // Bottom studio control deck
            Container(
              decoration: BoxDecoration(
                color: tokens.surface,
                border: Border(
                  top: BorderSide(color: tokens.border, width: 0.5),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 196,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: switch (_tab) {
                        _EditorTab.framing => _buildFramingControls(context),
                        _EditorTab.style => _buildStyleControls(context),
                        _EditorTab.timing => _buildTimingControls(context),
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: _TabPill(
                            icon: Icons.crop_rounded,
                            label: ht('hWallpaperEditorFraming'),
                            selected: _tab == _EditorTab.framing,
                            onTap: () =>
                                setState(() => _tab = _EditorTab.framing),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _TabPill(
                            icon: Icons.tune_rounded,
                            label: ht('hWallpaperEditorStyle'),
                            selected: _tab == _EditorTab.style,
                            onTap: () =>
                                setState(() => _tab = _EditorTab.style),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _TabPill(
                            icon: Icons.timelapse_rounded,
                            label: ht('hWallpaperEditorTiming'),
                            selected: _tab == _EditorTab.timing,
                            onTap: () =>
                                setState(() => _tab = _EditorTab.timing),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFramingControls(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final baseQuarter = ((_draft.rotationDeg / 90).round() * 90) % 360;
    final fineTilt = (_draft.rotationDeg - baseQuarter).clamp(-15.0, 15.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: Text(ht('hWallpaperEditorFitCover')),
              selected: _draft.fitMode == 'cover',
              onSelected: (_) => setState(
                () => _draft = _draft.copyWith(
                  fitMode: 'cover',
                  scale: 1.0,
                  offsetX: 0.0,
                  offsetY: 0.0,
                ),
              ),
            ),
            ChoiceChip(
              label: Text(ht('hWallpaperEditorFitContain')),
              selected: _draft.fitMode == 'contain',
              onSelected: (_) => setState(
                () => _draft = _draft.copyWith(
                  fitMode: 'contain',
                  scale: 1.0,
                  offsetX: 0.0,
                  offsetY: 0.0,
                ),
              ),
            ),
            ActionChip(
              avatar: const Icon(Icons.rotate_90_degrees_cw, size: 16),
              label: Text(ht('hWallpaperEditorRotate90')),
              onPressed: () => setState(() {
                final nextQuarter = (baseQuarter + 90) % 360;
                _draft = _draft.copyWith(rotationDeg: nextQuarter + fineTilt);
              }),
            ),
            FilterChip(
              avatar: const Icon(Icons.flip_rounded, size: 16),
              label: Text(isZh ? '水平翻转' : 'Flip H'),
              selected: _draft.flipHorizontal,
              onSelected: (v) =>
                  setState(() => _draft = _draft.copyWith(flipHorizontal: v)),
            ),
            if (_draft.hasCustomFraming)
              ActionChip(
                avatar: const Icon(Icons.restart_alt_rounded, size: 16),
                label: Text(ht('hWallpaperQueueResetFraming')),
                onPressed: _resetFraming,
              ),
          ],
        ),
        const SizedBox(height: 8),
        _SliderRow(
          label: ht('hWallpaperEditorTilt'),
          valueText: '${fineTilt.toStringAsFixed(0)}°',
          value: fineTilt,
          min: -15,
          max: 15,
          onChanged: (v) => setState(
            () => _draft = _draft.copyWith(rotationDeg: baseQuarter + v),
          ),
        ),
        if (!_draft.video)
          SwitchListTile.adaptive(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(ht('hWallpaperEditorBlurBackdrop')),
            value: _draft.blurBackdrop,
            onChanged: (v) =>
                setState(() => _draft = _draft.copyWith(blurBackdrop: v)),
          ),
      ],
    );
  }

  Widget _buildStyleControls(BuildContext context) {
    final isZh = HostStrings.locale.languageCode == 'zh';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_draft.video)
              FilterChip(
                avatar: Icon(
                  _draft.muted
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  size: 16,
                ),
                label: Text(isZh ? '静音' : 'Muted'),
                selected: _draft.muted,
                onSelected: (v) {
                  setState(() => _draft = _draft.copyWith(muted: v));
                  if (_videoReady && _video != null) {
                    unawaited(_video!.setVolume(v ? 0 : 1));
                  }
                },
              ),
            FilterChip(
              avatar: const Icon(Icons.invert_colors_rounded, size: 16),
              label: Text(isZh ? '反相' : 'Invert'),
              selected: _draft.invertColors,
              onSelected: (v) =>
                  setState(() => _draft = _draft.copyWith(invertColors: v)),
            ),
            if (_draft.hasVisualEffects)
              ActionChip(
                avatar: const Icon(Icons.restart_alt_rounded, size: 16),
                label: Text(isZh ? '重置效果' : 'Reset FX'),
                onPressed: _resetEffects,
              ),
          ],
        ),
        const SizedBox(height: 6),
        _SliderRow(
          label: ht('hWallpaperEditorDim'),
          valueText: '${(_draft.dim * 100).round()}%',
          value: _draft.dim,
          min: 0,
          max: 0.75,
          onChanged: (v) => setState(() => _draft = _draft.copyWith(dim: v)),
        ),
        _SliderRow(
          label: isZh ? '模糊' : 'Blur',
          valueText: _draft.blur.toStringAsFixed(1),
          value: _draft.blur,
          min: 0,
          max: 24,
          onChanged: (v) => setState(() => _draft = _draft.copyWith(blur: v)),
        ),
        _SliderRow(
          label: isZh ? '暗角' : 'Vignette',
          valueText: '${(_draft.vignette * 100).round()}%',
          value: _draft.vignette,
          min: 0,
          max: 0.8,
          onChanged: (v) =>
              setState(() => _draft = _draft.copyWith(vignette: v)),
        ),
        _SliderRow(
          label: isZh ? '曝光' : 'Exposure',
          valueText: _draft.exposure.toStringAsFixed(2),
          value: _draft.exposure,
          min: -1,
          max: 1,
          onChanged: (v) =>
              setState(() => _draft = _draft.copyWith(exposure: v)),
        ),
        _SliderRow(
          label: isZh ? '对比度' : 'Contrast',
          valueText: _draft.contrast.toStringAsFixed(2),
          value: _draft.contrast,
          min: 0.6,
          max: 1.8,
          onChanged: (v) =>
              setState(() => _draft = _draft.copyWith(contrast: v)),
        ),
        _SliderRow(
          label: isZh ? '饱和度' : 'Saturation',
          valueText: _draft.saturation.toStringAsFixed(2),
          value: _draft.saturation,
          min: 0,
          max: 2,
          onChanged: (v) =>
              setState(() => _draft = _draft.copyWith(saturation: v)),
        ),
        _SliderRow(
          label: isZh ? '色温' : 'Warmth',
          valueText: _draft.warmth.toStringAsFixed(2),
          value: _draft.warmth,
          min: -1,
          max: 1,
          onChanged: (v) => setState(() => _draft = _draft.copyWith(warmth: v)),
        ),
        _SliderRow(
          label: isZh ? '色调' : 'Tint',
          valueText: _draft.tint.toStringAsFixed(2),
          value: _draft.tint,
          min: -1,
          max: 1,
          onChanged: (v) => setState(() => _draft = _draft.copyWith(tint: v)),
        ),
        _SliderRow(
          label: isZh ? '色相' : 'Hue',
          valueText: '${_draft.hue.toStringAsFixed(0)}°',
          value: _draft.hue,
          min: -45,
          max: 45,
          onChanged: (v) => setState(() => _draft = _draft.copyWith(hue: v)),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              ht('hWallpaperEditorTransition'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const Spacer(),
            ChoiceChip(
              label: Text(ht('hWallpaperEditorTransitionFade')),
              selected: _draft.transition == 'fade',
              onSelected: (_) =>
                  setState(() => _draft = _draft.copyWith(transition: 'fade')),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: Text(ht('hWallpaperEditorTransitionNone')),
              selected: _draft.transition == 'none',
              onSelected: (_) =>
                  setState(() => _draft = _draft.copyWith(transition: 'none')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTimingControls(BuildContext context) {
    if (!_draft.video) {
      final seconds = (_draft.duration / 1000).clamp(0.5, 300.0);
      const presets = [3, 5, 10, 15, 30, 60];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in presets)
                ChoiceChip(
                  label: Text('${s}s'),
                  selected: (_draft.duration - s * 1000).abs() < 150,
                  onSelected: (_) => setState(
                    () => _draft = _draft.copyWith(start: 0, end: s * 1000),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _SliderRow(
            label: ht('hWallpaperQueueTrim'),
            valueText: '${seconds.toStringAsFixed(1)}s',
            value: seconds.clamp(1.0, 120.0),
            min: 1.0,
            max: 120.0,
            onChanged: (v) => setState(
              () => _draft = _draft.copyWith(
                start: 0,
                end: (v * 1000).round().clamp(500, _draft.limit),
              ),
            ),
          ),
        ],
      );
    }

    final maxMs = _draft.limit.toDouble().clamp(500.0, 3600000.0);
    final startVal = _draft.start.toDouble().clamp(0.0, maxMs - 500);
    final endVal = _draft.end.toDouble().clamp(startVal + 500, maxMs);
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              ht('hWallpaperEditorClipRange'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            Text(
              '${(startVal / 1000).toStringAsFixed(1)}s – ${(endVal / 1000).toStringAsFixed(1)}s',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        RangeSlider(
          values: RangeValues(startVal, endVal),
          min: 0,
          max: maxMs,
          onChanged: (range) {
            final s = range.start.round();
            final e = range.end.round();
            if (e - s < 500) return;
            setState(() => _draft = _draft.copyWith(start: s, end: e));
            if (_videoReady && _video != null) {
              unawaited(_video!.seekTo(Duration(milliseconds: s)));
            }
          },
        ),
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              ht('hWallpaperEditorSpeed'),
              style: Theme.of(context).textTheme.labelMedium,
            ),
            for (final sp in speeds)
              ChoiceChip(
                label: Text('${sp}x'),
                selected: (_draft.playbackSpeed - sp).abs() < 0.05,
                onSelected: (_) {
                  setState(() => _draft = _draft.copyWith(playbackSpeed: sp));
                  if (_videoReady && _video != null) {
                    unawaited(_video!.setPlaybackSpeed(sp));
                  }
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tokens = WowDesignTokens.of(context);
    return Material(
      color: selected ? colors.primaryContainer : tokens.subtle,
      borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? colors.onPrimaryContainer : tokens.muted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected ? colors.onPrimaryContainer : tokens.text,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 78,
          child: Text(label, style: Theme.of(context).textTheme.labelMedium),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 46,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// Bridges directly to the app's shared `pro_image_editor` configuration
/// (`imageEditorConfigs`) so users can apply filters, paint, text, and crop
/// to a queued wallpaper image without duplicating any image editor tooling.
class _WallpaperProImageBridgeScreen extends StatefulWidget {
  const _WallpaperProImageBridgeScreen({
    required this.filePath,
    required this.wallpaperAspectRatio,
  });

  final String filePath;
  final double wallpaperAspectRatio;

  @override
  State<_WallpaperProImageBridgeScreen> createState() =>
      _WallpaperProImageBridgeScreenState();
}

class _WallpaperProImageBridgeScreenState
    extends State<_WallpaperProImageBridgeScreen> {
  final _editorKey = GlobalKey<ProImageEditorState>();
  bool _capturing = false;
  bool _decodedReady = false;

  Future<void> _captureAndClose(ProImageEditorState editor) async {
    setState(() => _capturing = true);
    try {
      editor.layerInteractionManager.clearSelectedLayers();
      final bytes = await editor.captureEditorImage();
      if (mounted) Navigator.of(context).pop(bytes);
    } catch (_) {
      if (mounted) {
        setState(() => _capturing = false);
        showWowToast(context, ht('hWallpaperFailed'), tone: WowToastTone.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ProImageEditor.file(
      File(widget.filePath),
      key: _editorKey,
      configs: imageEditorConfigs(
        theme: theme,
        tokens: tokens,
        wallpaperAspectRatio: widget.wallpaperAspectRatio,
        reduceMotion: reduceMotion,
        pixelRatio: () => null,
        onFilters: (editor) =>
            unawaited(openEditorFilters(editor, canCommit: () => mounted)),
        wrapBody: (_, _, canvas) => Stack(
          fit: StackFit.expand,
          children: [
            canvas,
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _decodedReady ? 0.0 : 1.0,
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  child: ColoredBox(
                    color: tokens.canvas,
                    child: Image.file(
                      File(widget.filePath),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        appBar: (editor, rebuildStream) => ReactiveAppbar(
          stream: rebuildStream,
          builder: (_) => AppBar(
            backgroundColor: tokens.surface,
            foregroundColor: tokens.text,
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: _capturing ? null : () => Navigator.of(context).pop(),
            ),
            title: Text(ht('hWallpaperEditorProEdit')),
            actions: [
              IconButton(
                tooltip: ht('hUndo120'),
                onPressed: editor.canUndo && !_capturing
                    ? editor.undoAction
                    : null,
                icon: const Icon(Icons.undo_rounded),
              ),
              IconButton(
                tooltip: ht('hSave44'),
                onPressed: _capturing
                    ? null
                    : () => unawaited(_captureAndClose(editor)),
                icon: _capturing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check_rounded),
              ),
            ],
          ),
        ),
      ),
      callbacks: ProImageEditorCallbacks(
        onImageEditingComplete: (bytes) async {
          if (mounted) Navigator.of(context).pop(bytes);
        },
        mainEditorCallbacks: MainEditorCallbacks(
          onImageDecoded: () {
            if (!mounted) return;
            setState(() => _decodedReady = true);
          },
        ),
      ),
    );
  }
}
