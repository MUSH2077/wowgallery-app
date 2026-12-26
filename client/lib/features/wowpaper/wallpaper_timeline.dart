import '../../core/haptics.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'wallpaper_framing_preview.dart';
import 'wallpaper_queue_state.dart';

export 'wallpaper_queue_state.dart' show WallpaperClip;

/// Interactive wallpaper queue studio:
/// - Center phone-aspect-ratio framing canvas (pan / pinch-to-zoom / double-tap reset)
/// - Multi-segment scrubber & sculpted glowing playhead
/// - Horizontal timeline with trim handles and long-press multi-selection (move / duplicate / delete)
class WallpaperTimeline extends StatefulWidget {
  const WallpaperTimeline({
    super.key,
    required this.clips,
    required this.enabled,
    required this.onTrim,
    required this.onUpdateFraming,
    required this.onMoveSelected,
    required this.onDuplicateClips,
    required this.onRemoveSelected,
    required this.onEditClip,
    this.landedClip,
    this.wrapTrack,
    this.onSelectionModeChanged,
  });

  final List<WallpaperClip> clips;
  final bool enabled;
  final void Function(String id, int start, int end) onTrim;
  final void Function(
    String id, {
    required double scale,
    required double offsetX,
    required double offsetY,
  })
  onUpdateFraming;
  final void Function(List<String> ids, int direction) onMoveSelected;
  final void Function(List<String> ids) onDuplicateClips;
  final void Function(List<String> ids) onRemoveSelected;
  final void Function(WallpaperClip clip) onEditClip;
  final String? landedClip;
  final Widget Function(Widget)? wrapTrack;
  final ValueChanged<bool>? onSelectionModeChanged;

  @override
  State<WallpaperTimeline> createState() => _WallpaperTimelineState();
}

class _WallpaperTimelineState extends State<WallpaperTimeline>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _position = ValueNotifier<int>(0);
  final _track = ScrollController();
  late final _still = AnimationController(vsync: this)..addListener(_tick);
  VideoPlayerController? _video;
  Future<void>? _videoRelease;
  String? _selected;
  final Set<String> _multiSelected = <String>{};
  WallpaperGuideMode _guide = WallpaperGuideMode.none;
  bool _playing = false, _failed = false, _ready = false;
  int _revision = 0;
  double _trimDelta = 0;
  bool? _leading;

  bool get _selectionMode => _multiSelected.isNotEmpty;

  WallpaperClip? get _clip =>
      widget.clips.where((item) => item.id == _selected).firstOrNull;

  int get _total =>
      widget.clips.fold(0, (value, clip) => value + clip.duration);

  int _offsetOf(String id) {
    var offset = 0;
    for (final item in widget.clips) {
      if (item.id == id) break;
      offset += item.duration;
    }
    return offset;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.clips.isNotEmpty) {
      if (!_selectLanding()) _select(widget.clips.first);
    }
  }

  bool _selectLanding() {
    final index = widget.clips.indexWhere(
      (clip) => clip.id == widget.landedClip,
    );
    if (index < 0) return false;
    _select(widget.clips[index]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selected == widget.landedClip) _showClip(index);
    });
    return true;
  }

  @override
  void didUpdateWidget(covariant WallpaperTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final validIds = widget.clips.map((c) => c.id).toSet();
    final wasSelecting = _selectionMode;
    _multiSelected.removeWhere((id) => !validIds.contains(id));
    if (wasSelecting != _selectionMode) {
      widget.onSelectionModeChanged?.call(_selectionMode);
    }

    if (widget.landedClip != oldWidget.landedClip && _selectLanding()) return;
    final clip = _clip;
    final previous = oldWidget.clips
        .where((item) => item.id == _selected)
        .firstOrNull;
    if (clip == null) {
      if (widget.clips.isNotEmpty) {
        _select(widget.clips.first);
      } else if (previous != null) {
        _revision++;
        _still.stop();
        _discardVideo();
        _playing = false;
        _selected = null;
        _position.value = 0;
      }
    } else if (previous == null ||
        clip.path != previous.path ||
        clip.video != previous.video) {
      _select(clip);
    } else {
      if (clip.video &&
          clip.playbackSpeed != previous.playbackSpeed &&
          _ready &&
          _video != null) {
        unawaited(_video!.setPlaybackSpeed(clip.playbackSpeed));
      }
      if (clip.start != previous.start || clip.end != previous.end) {
        final at = (_position.value + previous.start - clip.start).clamp(
          0,
          clip.duration,
        );
        if (clip.video) {
          final player = _video;
          if (_ready && player != null) {
            final absolute = clip.start + at;
            if (absolute != player.value.position.inMilliseconds) {
              unawaited(_seekVideo(player, absolute));
            }
          }
        } else {
          _still.duration = Duration(milliseconds: clip.duration);
          _still.value = at / clip.duration;
        }
        _position.value = at;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _playing) _pause();
  }

  void _discardVideo() {
    final player = _video;
    _video = null;
    if (player == null) return;
    player.removeListener(_videoTick);
    _videoRelease = _releaseVideo(player);
  }

  Future<void> _releaseVideo(VideoPlayerController player) async {
    try {
      await player.dispose();
    } on PlatformException catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'wallpaper timeline',
        ),
      );
    }
  }

  void _select(WallpaperClip clip, {int at = 0, bool play = false}) {
    final revision = ++_revision;
    _still.stop();
    _discardVideo();
    setState(() {
      _selected = clip.id;
      _failed = false;
      _ready = clip.path != null && !clip.video;
      _playing = play && clip.path != null;
    });
    _position.value = at;
    if (clip.path case final path?) {
      if (clip.video) {
        unawaited(_prepareVideo(path, clip, revision));
      } else {
        _still.duration = Duration(milliseconds: clip.duration);
        _still.value = at / clip.duration;
        if (_playing) _still.forward();
      }
    }
  }

  Future<void> _prepareVideo(
    String path,
    WallpaperClip clip,
    int revision,
  ) async {
    await _videoRelease;
    if (!mounted || revision != _revision) return;
    final controller = VideoPlayerController.file(File(path));
    _video = controller;
    try {
      await controller.initialize();
      if (!mounted || revision != _revision) return;
      await controller.setVolume(0);
      await controller.setPlaybackSpeed(clip.playbackSpeed);
      if (!mounted || revision != _revision) return;
      final range = _clip ?? clip;
      await controller.seekTo(
        Duration(
          milliseconds: range.start + _position.value.clamp(0, range.duration),
        ),
      );
      if (!mounted || revision != _revision) return;
      controller.addListener(_videoTick);
      setState(() => _ready = true);
      if (_playing) await controller.play();
    } catch (_) {
      if (mounted && revision == _revision) _previewFailed();
    }
  }

  void _previewFailed() {
    _discardVideo();
    if (_failed) return;
    setState(() {
      _failed = true;
      _ready = false;
      _playing = false;
    });
  }

  void _tick() {
    final clip = _clip;
    if (clip == null || clip.video) return;
    _position.value = (_still.value * clip.duration).round();
    if (_playing && _still.isCompleted) _advance(clip);
  }

  void _videoTick() {
    final player = _video;
    final clip = _clip;
    if (player == null || clip == null) return;
    if (player.value.hasError) {
      _previewFailed();
      return;
    }
    final at = player.value.position.inMilliseconds - clip.start;
    _position.value = at.clamp(0, clip.duration);
    if (_playing && (at >= clip.duration || player.value.isCompleted)) {
      _advance(clip);
    }
  }

  void _advance(WallpaperClip clip) {
    final next = widget.clips.indexOf(clip) + 1;
    if (next < widget.clips.length) {
      _select(widget.clips[next], play: true);
      _showClip(next);
    } else {
      _pause();
    }
  }

  void _showClip(int index) {
    if (!_track.hasClients) return;
    final left = widget.clips
        .take(index)
        .fold(0.0, (x, clip) => x + _width(clip) + WowDesignTokens.space4);
    final viewport = _track.position.viewportDimension;
    if (left >= _track.offset && left < _track.offset + viewport - 48) return;
    final target = left.clamp(0.0, _track.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      _track.jumpTo(target);
    } else {
      unawaited(
        _track.animateTo(
          target,
          duration: WowDesignTokens.fastMotion,
          curve: WowDesignTokens.emphasizedDecelerate,
        ),
      );
    }
  }

  void _pause() {
    _still.stop();
    setState(() => _playing = false);
    final player = _video;
    if (player != null && _ready) {
      unawaited(_changeVideoPlayback(player, false));
    }
  }

  Future<void> _changeVideoPlayback(
    VideoPlayerController player,
    bool play,
  ) async {
    try {
      if (play) {
        await player.play();
      } else {
        await player.pause();
      }
    } catch (_) {
      if (mounted && identical(_video, player)) _previewFailed();
    }
  }

  void _toggle() {
    final clip = _clip;
    if (clip == null || !_ready) return;
    if (_playing) {
      _pause();
    } else if (_position.value >= clip.duration) {
      _select(widget.clips.first, play: true);
      _showClip(0);
    } else {
      setState(() => _playing = true);
      final player = _video;
      if (player != null) {
        unawaited(_changeVideoPlayback(player, true));
      } else {
        _still.forward();
      }
    }
  }

  void _seek(int target) {
    var remaining = target;
    for (final clip in widget.clips) {
      if (remaining <= clip.duration) {
        if (_selected == clip.id && _ready) {
          if (_playing) _pause();
          final player = _video;
          if (player != null) {
            unawaited(_seekVideo(player, clip.start + remaining));
          } else {
            _still.value = remaining / clip.duration;
          }
          _position.value = remaining;
        } else {
          _select(clip, at: remaining);
          _showClip(widget.clips.indexOf(clip));
        }
        return;
      }
      remaining -= clip.duration;
    }
  }

  Future<void> _seekVideo(VideoPlayerController player, int at) async {
    try {
      await player.seekTo(Duration(milliseconds: at));
    } catch (_) {
      if (mounted && identical(_video, player)) _previewFailed();
    }
  }

  void _enterSelection(WallpaperClip clip) {
    if (!widget.enabled) return;
    if (_playing) _pause();
    unawaited(WowHaptics.mediumImpact());
    final wasSelecting = _selectionMode;
    setState(() {
      _multiSelected.add(clip.id);
      if (_selected != clip.id) _select(clip);
    });
    if (!wasSelecting) widget.onSelectionModeChanged?.call(true);
  }

  void _toggleSelection(WallpaperClip clip) {
    final wasSelecting = _selectionMode;
    setState(() {
      if (!_multiSelected.remove(clip.id)) {
        _multiSelected.add(clip.id);
      }
    });
    if (wasSelecting != _selectionMode) {
      widget.onSelectionModeChanged?.call(_selectionMode);
    }
  }

  void _clearSelection() {
    if (!_selectionMode) return;
    setState(() => _multiSelected.clear());
    widget.onSelectionModeChanged?.call(false);
  }

  void _toggleSelectAll() {
    setState(() {
      if (_multiSelected.length == widget.clips.length) {
        _multiSelected.clear();
        widget.onSelectionModeChanged?.call(false);
      } else {
        _multiSelected
          ..clear()
          ..addAll(widget.clips.map((c) => c.id));
      }
    });
  }

  void _cycleGuide() {
    setState(() {
      _guide = switch (_guide) {
        WallpaperGuideMode.none => WallpaperGuideMode.lockScreen,
        WallpaperGuideMode.lockScreen => WallpaperGuideMode.homeScreen,
        WallpaperGuideMode.homeScreen => WallpaperGuideMode.none,
      };
    });
  }

  double _width(WallpaperClip clip, [int? duration]) =>
      ((duration ?? clip.duration) / 24.0).clamp(144.0, 1400.0);

  double _extraTextHeight(BuildContext context) =>
      math.max(0, (MediaQuery.textScalerOf(context).scale(14) - 14) * 3.0);

  String _time(int milliseconds) {
    final seconds = milliseconds ~/ 1000;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  String _shortLength(int milliseconds) =>
      '${(milliseconds / 1000).toStringAsFixed(1)}s';

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revision++;
    _discardVideo();
    _still.dispose();
    _track.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clip = _clip;
    if (clip == null) return const SizedBox.shrink();
    final tokens = WowDesignTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : WowDesignTokens.fastMotion;
    final screenH = MediaQuery.sizeOf(context).height;
    final previewHeight = (screenH * 0.40).clamp(210.0, 380.0);
    final activeIndex = widget.clips.indexOf(clip);

    final font = Theme.of(context).textTheme.labelMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: tokens.muted,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Center Stage: Phone-aspect-ratio interactive framing box
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space16,
            WowDesignTokens.space8,
            WowDesignTokens.space16,
            WowDesignTokens.space8,
          ),
          child: SizedBox(
            height: previewHeight,
            child: Stack(
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: WallpaperFramingPreview(
                    clip: clip,
                    videoController: _video,
                    videoReady: _ready,
                    failed: _failed,
                    enabled: widget.enabled && !_selectionMode,
                    guide: _guide,
                    onFramingStart: () {
                      if (_playing) _pause();
                    },
                    onFramingCommit: (framing) => widget.onUpdateFraming(
                      clip.id,
                      scale: framing.scale,
                      offsetX: framing.offsetX,
                      offsetY: framing.offsetY,
                    ),
                  ),
                ),
                // Right-side floating studio quick-tools beside the phone frame
                PositionedDirectional(
                  end: 0,
                  top: 4,
                  bottom: 4,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _PreviewActionChip(
                        tooltip: ht('hWallpaperQueueEditClip'),
                        icon: Icons.tune_rounded,
                        highlighted: true,
                        onPressed: widget.enabled
                            ? () {
                                if (_playing) _pause();
                                widget.onEditClip(clip);
                              }
                            : null,
                      ),
                      const SizedBox(height: WowDesignTokens.space8),
                      _PreviewActionChip(
                        tooltip: switch (_guide) {
                          WallpaperGuideMode.none => ht(
                            'hWallpaperEditorGuideLock',
                          ),
                          WallpaperGuideMode.lockScreen => ht(
                            'hWallpaperEditorGuideHome',
                          ),
                          WallpaperGuideMode.homeScreen => ht(
                            'hWallpaperEditorGuideNone',
                          ),
                        },
                        icon: switch (_guide) {
                          WallpaperGuideMode.none => Icons.smartphone_outlined,
                          WallpaperGuideMode.lockScreen =>
                            Icons.lock_clock_outlined,
                          WallpaperGuideMode.homeScreen =>
                            Icons.grid_view_rounded,
                        },
                        highlighted: _guide != WallpaperGuideMode.none,
                        onPressed: _cycleGuide,
                      ),
                      if (clip.hasCustomFraming) ...[
                        const SizedBox(height: WowDesignTokens.space8),
                        _PreviewActionChip(
                          tooltip: ht('hWallpaperQueueResetFraming'),
                          icon: Icons.restart_alt_rounded,
                          onPressed: widget.enabled
                              ? () => widget.onUpdateFraming(
                                  clip.id,
                                  scale: 1.0,
                                  offsetX: 0.0,
                                  offsetY: 0.0,
                                )
                              : null,
                        ),
                      ],
                    ],
                  ),
                ),
                // Left-top subtle clip position counter
                PositionedDirectional(
                  start: 0,
                  top: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.raised,
                      borderRadius: BorderRadius.circular(
                        WowDesignTokens.pillRadius,
                      ),
                      border: Border.all(color: tokens.border, width: 0.5),
                    ),
                    child: Text(
                      '${activeIndex + 1} / ${widget.clips.length}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: tokens.muted,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Transport + Multi-segment Progress Scrubber
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WowDesignTokens.space12,
          ),
          child: ValueListenableBuilder<int>(
            valueListenable: _position,
            builder: (context, position, _) {
              final cursor = (_offsetOf(clip.id) + position).clamp(0, _total);
              return Row(
                children: [
                  Material(
                    color: _playing ? colors.primary : tokens.subtle,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: IconButton(
                      tooltip: ht(
                        _playing
                            ? 'hWallpaperQueuePausePreview'
                            : 'hWallpaperQueuePlayPreview',
                      ),
                      onPressed: _ready ? _toggle : null,
                      color: _playing ? colors.onPrimary : tokens.text,
                      icon: Icon(
                        _playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                  ),
                  const SizedBox(width: WowDesignTokens.space8),
                  Text('${_time(cursor)} / ${_time(_total)}', style: font),
                  const SizedBox(width: WowDesignTokens.space8),
                  Expanded(
                    child: _SegmentedTimelineScrub(
                      clips: widget.clips,
                      cursor: cursor,
                      total: _total,
                      enabled: widget.enabled,
                      onSeek: _seek,
                      time: _time,
                    ),
                  ),
                ],
              );
            },
          ),
        ),

        const SizedBox(height: WowDesignTokens.space4),

        // Timeline Track (wrapped with DropTarget if provided)
        _timelineTrack(motion),

        const SizedBox(height: WowDesignTokens.space8),

        // Contextual Bar: Multi-Selection Mode vs Single-Clip Quick Actions
        AnimatedSwitcher(
          duration: motion,
          child: _selectionMode
              ? _selectionBar(context)
              : _clipQuickBar(context, clip),
        ),
      ],
    );
  }

  Widget _selectionBar(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    final ids = widget.clips
        .where((c) => _multiSelected.contains(c.id))
        .map((c) => c.id)
        .toList(growable: false);
    final firstIdx = widget.clips.indexWhere(
      (c) => _multiSelected.contains(c.id),
    );
    final lastIdx = widget.clips.lastIndexWhere(
      (c) => _multiSelected.contains(c.id),
    );
    final canMoveLeft = widget.enabled && firstIdx > 0;
    final canMoveRight =
        widget.enabled && lastIdx >= 0 && lastIdx < widget.clips.length - 1;
    final allSelected = _multiSelected.length == widget.clips.length;

    return Padding(
      key: const ValueKey('wallpaper-selection-bar'),
      padding: const EdgeInsets.symmetric(horizontal: WowDesignTokens.space16),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: WowDesignTokens.space12,
          vertical: WowDesignTokens.space4,
        ),
        decoration: BoxDecoration(
          color: colors.secondaryContainer.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
          border: Border.all(
            color: colors.primary.withValues(alpha: 0.35),
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: ht('hCancel393'),
              visualDensity: VisualDensity.compact,
              onPressed: _clearSelection,
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
            Text(
              ht('hWallpaperQueueSelectedCount', [ids.length]),
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            IconButton(
              tooltip: ht('hDownloadSelectRecords'),
              visualDensity: VisualDensity.compact,
              onPressed: _toggleSelectAll,
              icon: Icon(
                allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
                size: 20,
              ),
            ),
            IconButton(
              tooltip: ht('hWallpaperQueueMoveEarlier'),
              visualDensity: VisualDensity.compact,
              onPressed: canMoveLeft
                  ? () => widget.onMoveSelected(ids, -1)
                  : null,
              icon: const Icon(Icons.arrow_back_rounded, size: 20),
            ),
            IconButton(
              tooltip: ht('hWallpaperQueueMoveLater'),
              visualDensity: VisualDensity.compact,
              onPressed: canMoveRight
                  ? () => widget.onMoveSelected(ids, 1)
                  : null,
              icon: const Icon(Icons.arrow_forward_rounded, size: 20),
            ),
            IconButton(
              tooltip: ht('hWallpaperQueueDuplicateClip'),
              visualDensity: VisualDensity.compact,
              onPressed: widget.enabled
                  ? () {
                      widget.onDuplicateClips(ids);
                      _clearSelection();
                    }
                  : null,
              icon: const Icon(Icons.content_copy_rounded, size: 19),
            ),
            IconButton(
              tooltip: ht('hWallpaperQueueRemove'),
              visualDensity: VisualDensity.compact,
              color: tokens.danger,
              onPressed: widget.enabled
                  ? () {
                      widget.onRemoveSelected(ids);
                      _clearSelection();
                    }
                  : null,
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  Widget _clipQuickBar(BuildContext context, WallpaperClip clip) {
    final tokens = WowDesignTokens.of(context);
    return Padding(
      key: const ValueKey('wallpaper-clip-quick-bar'),
      padding: const EdgeInsets.symmetric(horizontal: WowDesignTokens.space16),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: WowDesignTokens.space8,
              runSpacing: WowDesignTokens.space4,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.tune_rounded, size: 16),
                  label: Text(ht('hWallpaperQueueEditClip')),
                  onPressed: widget.enabled
                      ? () {
                          if (_playing) _pause();
                          widget.onEditClip(clip);
                        }
                      : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.timelapse_rounded, size: 16),
                  label: Text(_shortLength(clip.duration)),
                  tooltip: ht('hWallpaperQueueTrim'),
                  onPressed: widget.enabled ? () => _editRange(clip) : null,
                ),
                ActionChip(
                  avatar: const Icon(Icons.content_copy_rounded, size: 15),
                  label: Text(ht('hWallpaperQueueDuplicateClip')),
                  onPressed: widget.enabled
                      ? () => widget.onDuplicateClips([clip.id])
                      : null,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: ht('hWallpaperQueueRemove'),
            color: tokens.danger,
            onPressed: widget.enabled
                ? () => widget.onRemoveSelected([clip.id])
                : null,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
    );
  }

  Widget _timelineTrack(Duration motion) {
    final track = SizedBox(
      height: 112 + _extraTextHeight(context),
      child: ListView.builder(
        controller: _track,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: WowDesignTokens.space16,
          vertical: WowDesignTokens.space4,
        ),
        itemCount: widget.clips.length,
        itemBuilder: (context, i) => _tile(widget.clips[i], i, motion),
      ),
    );
    return widget.wrapTrack?.call(track) ?? track;
  }

  Widget _tile(WallpaperClip clip, int index, Duration motion) {
    final active = clip.id == _selected;
    final checked = _multiSelected.contains(clip.id);
    final draft = active && _leading != null
        ? clip.trim(leading: _leading!, delta: _trimDelta.round())
        : (start: clip.start, end: clip.end);
    final width = _width(clip, draft.end - draft.start);
    final colors = Theme.of(context).colorScheme;
    final tokens = WowDesignTokens.of(context);
    final cardHeight = 82 + _extraTextHeight(context);

    final tile = Padding(
      padding: const EdgeInsets.only(right: WowDesignTokens.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 3),
            child: Text(
              _time(_offsetOf(clip.id)),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: active ? colors.primary : tokens.muted,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          AnimatedContainer(
            duration: _leading == null ? motion : Duration.zero,
            width: width,
            height: cardHeight,
            decoration: BoxDecoration(
              color: checked
                  ? colors.primaryContainer
                  : active
                  ? colors.secondaryContainer
                  : tokens.raised,
              borderRadius: BorderRadius.circular(
                WowDesignTokens.controlRadius,
              ),
              border: Border.all(
                color: checked || active ? colors.primary : tokens.border,
                width: checked || active ? 2.0 : 0.8,
              ),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: colors.primary.withValues(alpha: 0.22),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Crisp full-bleed media thumbnail
                if (!clip.video && clip.path != null)
                  Positioned.fill(
                    child: Image.file(
                      File(clip.path!),
                      fit: BoxFit.cover,
                      cacheWidth: 280,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                // Gradient readability scrim
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(
                            alpha: clip.video ? 0.12 : 0.20,
                          ),
                          Colors.black.withValues(
                            alpha: clip.video ? 0.25 : 0.62,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Tap & Long-press interaction layer
                Positioned.fill(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        if (_selectionMode) {
                          _toggleSelection(clip);
                        } else if (!active) {
                          _select(clip);
                        }
                      },
                      onLongPress: () => _enterSelection(clip),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xAA000000),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        clip.video
                                            ? Icons.videocam_rounded
                                            : Icons.image_rounded,
                                        size: 11,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '#${index + 1}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                if (_selectionMode)
                                  Container(
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      color: checked
                                          ? colors.primary
                                          : const Color(0x88000000),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: checked
                                        ? Icon(
                                            Icons.check_rounded,
                                            size: 13,
                                            color: colors.onPrimary,
                                          )
                                        : null,
                                  ),
                              ],
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    clip.title.isEmpty
                                        ? ht('hWallpaperQueueUntitled')
                                        : clip.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      shadows: [
                                        Shadow(
                                          color: Color(0x80000000),
                                          blurRadius: 4,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xB8000000),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    _shortLength(draft.end - draft.start),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Rich sculpted playhead + elapsed progress tint (active clip)
                if (active && !_selectionMode)
                  ValueListenableBuilder<int>(
                    valueListenable: _position,
                    builder: (context, ms, _) {
                      final fraction = (ms / clip.duration).clamp(0.0, 1.0);
                      final headX = (width - 12) * fraction;
                      return Stack(
                        children: [
                          PositionedDirectional(
                            start: 0,
                            top: 0,
                            bottom: 0,
                            width: (width * fraction).clamp(0.0, width),
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      colors.primary.withValues(alpha: 0.14),
                                      colors.primary.withValues(alpha: 0.30),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          PositionedDirectional(
                            start: headX,
                            top: 0,
                            bottom: 0,
                            child: IgnorePointer(
                              child: _SculptedPlayhead(color: colors.primary),
                            ),
                          ),
                        ],
                      );
                    },
                  ),

                // Active trim handles (preserved keys for reliable dragging & tests)
                if (active && !_selectionMode && clip.video)
                  _handle(clip, leading: true),
                if (active && !_selectionMode) _handle(clip, leading: false),
              ],
            ),
          ),
        ],
      ),
    );
    return KeyedSubtree(
      key: ValueKey(clip.id),
      child: clip.id != widget.landedClip || motion == Duration.zero
          ? tile
          : TweenAnimationBuilder<double>(
              duration: WowDesignTokens.standardMotion,
              curve: WowDesignTokens.standardEasing,
              tween: Tween(begin: 0, end: 1),
              child: RepaintBoundary(child: tile),
              builder: (_, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, (1 - value) * -10),
                  child: child,
                ),
              ),
            ),
    );
  }

  Widget _handle(WallpaperClip clip, {required bool leading}) {
    final colors = Theme.of(context).colorScheme;
    return PositionedDirectional(
      start: leading ? 0 : null,
      end: leading ? null : 0,
      top: 0,
      bottom: 0,
      width: 48,
      child: GestureDetector(
        key: ValueKey((clip.id, leading)),
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: !widget.enabled
            ? null
            : (_) {
                if (_playing) _pause();
                setState(() {
                  _trimDelta = 0;
                  _leading = leading;
                });
              },
        onHorizontalDragUpdate: !widget.enabled
            ? null
            : (event) => setState(() {
                final direction =
                    Directionality.of(context) == TextDirection.rtl ? -1 : 1;
                _trimDelta +=
                    direction * event.delta.dx * clip.duration / _width(clip);
              }),
        onHorizontalDragCancel: !widget.enabled
            ? null
            : () => setState(() => _leading = null),
        onHorizontalDragEnd: !widget.enabled
            ? null
            : (_) {
                final range = clip.trim(
                  leading: leading,
                  delta: _trimDelta.round(),
                );
                setState(() => _leading = null);
                if (range.start != clip.start || range.end != clip.end) {
                  widget.onTrim(clip.id, range.start, range.end);
                }
              },
        child: Align(
          alignment: leading
              ? AlignmentDirectional.centerStart
              : AlignmentDirectional.centerEnd,
          child: Container(
            width: 14,
            height: 36,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Center(
              child: Container(
                width: 2.5,
                height: 14,
                decoration: BoxDecoration(
                  color: colors.onPrimary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editRange(WallpaperClip clip) async {
    if (_playing) _pause();
    final amount = await showDialog<int>(
      context: context,
      builder: (context) => _DurationDialog(clip),
    );
    if (amount == null || !mounted || _clip?.id != clip.id) return;
    widget.onTrim(clip.id, clip.start, clip.start + amount);
  }
}

/// Sculpted glowing playhead indicator (top pointer cap + glowing beam).
class _SculptedPlayhead extends StatelessWidget {
  const _SculptedPlayhead({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 12,
      child: Column(
        children: [
          CustomPaint(
            size: const Size(12, 9),
            painter: _PlayheadCapPainter(color),
          ),
          Expanded(
            child: Container(
              width: 3,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(2),
                ),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.72),
                    blurRadius: 8,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Center(
                child: Container(
                  width: 1,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayheadCapPainter extends CustomPainter {
  const _PlayheadCapPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(1.5, 0)
      ..lineTo(size.width - 1.5, 0)
      ..quadraticBezierTo(size.width, 0, size.width, 2)
      ..lineTo(size.width, size.height * 0.52)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(0, size.height * 0.52)
      ..lineTo(0, 2)
      ..quadraticBezierTo(0, 0, 1.5, 0)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      Offset(size.width / 2, size.height * 0.36),
      1.6,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _PlayheadCapPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _PreviewActionChip extends StatelessWidget {
  const _PreviewActionChip({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.highlighted = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: highlighted ? colors.primaryContainer : tokens.raised,
        shape: CircleBorder(
          side: BorderSide(
            color: highlighted
                ? colors.primary.withValues(alpha: 0.5)
                : tokens.border,
            width: 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(
            icon,
            size: 20,
            color: highlighted ? colors.onPrimaryContainer : tokens.text,
          ),
        ),
      ),
    );
  }
}

/// Multi-segment timeline progress scrubber showing each clip boundary and a
/// glowing draggable playhead thumb.
class _SegmentedTimelineScrub extends StatefulWidget {
  const _SegmentedTimelineScrub({
    required this.clips,
    required this.cursor,
    required this.total,
    required this.enabled,
    required this.onSeek,
    required this.time,
  });

  final List<WallpaperClip> clips;
  final int cursor, total;
  final bool enabled;
  final ValueChanged<int> onSeek;
  final String Function(int) time;

  @override
  State<_SegmentedTimelineScrub> createState() =>
      _SegmentedTimelineScrubState();
}

class _SegmentedTimelineScrubState extends State<_SegmentedTimelineScrub> {
  double? _draftMs;

  void _scrubTo(double localX, double width) {
    if (!widget.enabled || widget.total <= 0 || width <= 0) return;
    final ratio = (localX / width).clamp(0.0, 1.0);
    final ms = ratio * widget.total;
    setState(() => _draftMs = ms);
  }

  void _commitScrub() {
    final value = _draftMs;
    if (value == null) return;
    setState(() => _draftMs = null);
    widget.onSeek(value.round().clamp(0, widget.total));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tokens = WowDesignTokens.of(context);
    final total = math.max(1, widget.total);
    final current = (_draftMs ?? widget.cursor.toDouble()).clamp(
      0.0,
      total.toDouble(),
    );
    final progress = current / total;
    final dragging = _draftMs != null;

    return Semantics(
      slider: true,
      value: widget.time(current.round()),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final thumbSize = dragging ? 18.0 : 14.0;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: !widget.enabled
                ? null
                : (d) {
                    _scrubTo(d.localPosition.dx, width);
                    _commitScrub();
                  },
            onHorizontalDragStart: !widget.enabled
                ? null
                : (d) => _scrubTo(d.localPosition.dx, width),
            onHorizontalDragUpdate: !widget.enabled
                ? null
                : (d) => _scrubTo(d.localPosition.dx, width),
            onHorizontalDragEnd: !widget.enabled ? null : (_) => _commitScrub(),
            onHorizontalDragCancel: () => setState(() => _draftMs = null),
            child: SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  CustomPaint(
                    size: Size(width, 10),
                    painter: _SegmentedTrackPainter(
                      clips: widget.clips,
                      total: total,
                      progress: progress,
                      activeColor: colors.primary,
                      inactiveColor: tokens.subtle,
                    ),
                  ),
                  Positioned(
                    left: (progress * (width - thumbSize)).clamp(
                      0.0,
                      math.max(0.0, width - thumbSize),
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 100),
                      width: thumbSize,
                      height: thumbSize,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.2),
                        boxShadow: [
                          BoxShadow(
                            color: colors.primary.withValues(alpha: 0.55),
                            blurRadius: dragging ? 10 : 6,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SegmentedTrackPainter extends CustomPainter {
  const _SegmentedTrackPainter({
    required this.clips,
    required this.total,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
  });

  final List<WallpaperClip> clips;
  final int total;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final trackHeight = 6.0;
    final top = (size.height - trackHeight) / 2;
    const gap = 3.0;
    final count = clips.length;
    final usable = math.max(1.0, size.width - gap * math.max(0, count - 1));
    final progressX = size.width * progress;
    var x = 0.0;

    final inactivePaint = Paint()..color = inactiveColor;
    final activePaint = Paint()..color = activeColor;

    for (var i = 0; i < count; i++) {
      final segW = math.max(4.0, usable * (clips[i].duration / total));
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, top, segW, trackHeight),
        const Radius.circular(3),
      );
      canvas.drawRRect(rect, inactivePaint);

      final filled = (progressX - x).clamp(0.0, segW);
      if (filled > 0.5) {
        canvas.save();
        canvas.clipRRect(rect);
        canvas.drawRect(
          Rect.fromLTWH(x, top, filled, trackHeight),
          activePaint,
        );
        canvas.restore();
      }
      x += segW + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _SegmentedTrackPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.total != total ||
      oldDelegate.clips.length != clips.length ||
      oldDelegate.activeColor != activeColor;
}

class _DurationDialog extends StatefulWidget {
  const _DurationDialog(this.clip);
  final WallpaperClip clip;

  @override
  State<_DurationDialog> createState() => _DurationDialogState();
}

class _DurationDialogState extends State<_DurationDialog> {
  late double _seconds = widget.clip.duration / 1000;

  @override
  Widget build(BuildContext context) {
    final max = (widget.clip.limit - widget.clip.start) / 1000;
    final min = math.min(.5, max);
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
      ),
      title: Text(ht('hWallpaperQueueTrim')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(ht('hWallpaperQueueSeconds', [_seconds.toStringAsFixed(1)])),
          Slider(
            min: min,
            max: max,
            value: _seconds.clamp(min, max),
            onChanged: (value) => setState(() => _seconds = value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((_seconds * 1000).round()),
          child: Text(MaterialLocalizations.of(context).okButtonLabel),
        ),
      ],
    );
  }
}
