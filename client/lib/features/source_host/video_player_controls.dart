import '../../shared/widgets/inertial_scrub.dart';
import '../../core/haptics.dart';
import '../../core/design_tokens.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, SemanticsRole;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../shared/widgets/gallery_panels.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../plugins/video_playback.dart';
import '../../plugins/playback_plan.dart' show SleepCountdown;
import 'gallery_community_segments.dart' show CommunitySegmentMarker;
import 'source_widgets.dart';
import 'video_window.dart';
import '../../shared/widgets/wow_toast.dart';

import 'package:flutter/semantics.dart' show CustomSemanticsAction;

part 'video_flow_controls.dart';

/// The portrait tab strip outlives the player's auto-hiding overlay. Bind it
/// only to the controls in this route, and never retain a departed player.
class DetailDanmakuScope extends InheritedWidget {
  const DetailDanmakuScope({
    required this.controller,
    required super.child,
    super.key,
  });

  final DetailDanmakuController? controller;

  @override
  bool updateShouldNotify(DetailDanmakuScope oldWidget) =>
      controller != oldWidget.controller;
}

class DetailDanmakuController extends ChangeNotifier {
  _VideoPlayerControlsState? _owner;
  (bool, bool, bool)? _display;
  bool _pending = false;

  void _update(_VideoPlayerControlsState? owner) {
    final display = owner == null
        ? null
        : (
            owner.widget.danmakuEnabled,
            owner.widget.active && owner.player.firstFrameReady,
            owner._hasDanmakuButton,
          );
    if (_owner == owner && display == _display) return;
    _owner = owner;
    _display = display;
    // Media and tabs are sibling subtrees. A part change can replace the
    // owner while layouts are being built.
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (hasListeners) notifyListeners();
    });
  }

  Widget beside(Widget tabs) => ListenableBuilder(
    listenable: this,
    child: tabs,
    builder: (context, child) {
      final owner = _owner;
      return Row(
        children: [
          Expanded(child: child!),
          if (owner != null && owner.mounted) ...[
            owner._danmakuButton(inTabs: true),
            if (owner._hasDanmakuButton)
              owner._danmakuSettingsButton(inTabs: true),
            const SizedBox(width: 8),
          ],
        ],
      );
    },
  );
}

const _detailSaveAction = 'save-detail';

String videoTime(Duration time) {
  final seconds = time.inSeconds.clamp(0, 1 << 40);
  final tail =
      '${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';
  return seconds >= 3600
      ? '${seconds ~/ 3600}:$tail'
      : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Presentation only: authorization, engine ownership and progress stay with
/// GalleryVideo and VideoPlaybackController.
class VideoPlayerControls extends StatefulWidget {
  const VideoPlayerControls({
    required this.player,
    required this.media,
    required this.title,
    required this.active,
    required this.fullscreen,
    required this.onFullscreen,
    this.flow,
    this.flowActions,
    this.onComments,
    this.onLike,
    this.onDetails,
    this.creator,
    this.avatar,
    this.onCreator,
    this.onOpenFeed,
    this.onQueue,
    this.onSleep,
    this.onListening,
    this.sleepLabel,
    this.listening = false,
    this.compact = false,
    this.showProgress = true,
    this.showVideoOutput = true,
    this.qualityLabel,
    this.onClose,
    this.onSave,
    this.onWallpaper,
    this.onWallpaperQueue,
    this.saveLabel,
    this.onFormats,
    this.onSubtitles,
    this.onEpisodes,
    this.subtitlesEnabled = false,
    this.onMiniPlayer,
    this.onPictureInPicture,
    this.autoPictureInPicture,
    this.onToggleAutoPictureInPicture,
    this.videoKey,
    this.detailControls = false,
    this.onControlsChanged,
    this.onPopupChanged,
    this.onPlaybackIntent,
    this.onActivate,
    this.onHorizontalSwipe,
    this.pageLabel,
    this.poster,
    this.overlay,
    this.onDanmaku,
    this.danmakuEnabled = false,
    this.danmakuSettingsBuilder,
    this.onDanmakuSettings,
    this.onCommunitySegments,
    this.communitySegmentsEnabled = false,
    this.communitySegments,
    this.timelineSegments = const [],
    this.seekStepSeconds = 10,
    this.longPressSpeed = 2.0,
    this.onMutedChanged,
    this.onSpeedChanged,
    super.key,
  });
  final VideoPlaybackController player;
  final SourceMediaItem media;
  final String title;
  final bool active, fullscreen, compact, showProgress, showVideoOutput;
  final String? qualityLabel;
  final VoidCallback onFullscreen;
  final VoidCallback? onClose;
  final Future<void> Function(String?)? onSave;
  final Future<void> Function()? onWallpaper, onWallpaperQueue;
  final String? saveLabel;
  final Future<void> Function()? onFormats;
  final Future<void> Function()? onSubtitles;

  /// Opens the current full-screen directory. Cancel leaves playback untouched.
  final Future<void> Function()? onEpisodes;
  final bool subtitlesEnabled;
  final Future<void> Function()? onMiniPlayer,
      onPictureInPicture,
      onToggleAutoPictureInPicture;
  final bool? autoPictureInPicture;
  final Key? videoKey;
  final Future<void> Function()? onQueue, onSleep;
  final VoidCallback? onListening;
  final bool listening;
  final String? sleepLabel;
  final VideoFlowChrome? flow;
  final Widget? flowActions;
  final VoidCallback? onComments, onLike, onDetails, onCreator, onOpenFeed;
  final String? creator;
  final Widget? avatar;
  final bool detailControls;
  final ValueChanged<bool>? onControlsChanged, onPopupChanged;
  final ValueChanged<bool>? onPlaybackIntent;
  final VoidCallback? onActivate;
  final ValueChanged<int>? onHorizontalSwipe;
  final String? pageLabel;
  final Widget? poster;
  final Widget? overlay;
  final VoidCallback? onDanmaku;
  final bool danmakuEnabled;
  final Widget Function(VoidCallback close)? danmakuSettingsBuilder;
  final VoidCallback? onDanmakuSettings;
  final VoidCallback? onCommunitySegments;
  final bool communitySegmentsEnabled;
  final Widget Function(
    bool showList,
    bool interactive,
    ValueChanged<bool> onMenuChanged,
  )?
  communitySegments;
  final List<CommunitySegmentMarker> timelineSegments;
  final int seekStepSeconds;
  final double longPressSpeed;
  final ValueChanged<bool>? onMutedChanged;
  final ValueChanged<double>? onSpeedChanged;

  @override
  State<VideoPlayerControls> createState() => _VideoPlayerControlsState();
}

class _VideoPlayerControlsState extends State<VideoPlayerControls>
    with WidgetsBindingObserver {
  Timer? _hide;
  Timer? _feedbackTimer;
  Timer? _togglePulseTimer;
  IconData? _togglePulseIcon;
  bool _visible = true, _popup = false, _dragging = false, _skipping = false;
  bool _locked = false;
  bool _drawerOpen = false;
  bool _horizontalActive = false, _verticalActive = false, _disposing = false;
  bool _verticalFullscreenGesture = false;
  double _horizontalDrag = 0;
  double _verticalDragPixels = 0;
  Offset _gestureOrigin = Offset.zero;
  double _seekStart = 0;
  double? _heldSpeed;
  double? _activeHoldSpeed;
  double? _holdStartX;
  int _windowEpoch = 0;
  bool _windowChanged = false, _verticalBrightness = false;
  double? _verticalBase;
  double _verticalDelta = 0;
  double? _feedbackValue;
  bool _feedbackIsBrightness = false;
  String? _feedback;
  bool _wasPlaying = false;
  bool _accessibleNavigation = false;
  double? _position;
  int _seekEpoch = 0;
  VideoPlaybackController get player => widget.player;
  DetailDanmakuController? _tabs;
  DetailDanmakuController? _boundTabs;

  void _bindTabs(DetailDanmakuController? next) {
    if (_boundTabs != next && _boundTabs?._owner == this) {
      _boundTabs!._update(null);
    }
    _boundTabs = next;
    next?._update(this);
  }

  @override
  void initState() {
    super.initState();
    widget.flow?.menu?._owner = this;
    WidgetsBinding.instance.addObserver(this);
    player.addListener(_changed);
    _wasPlaying = player.value?.isPlaying == true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabs = context
        .dependOnInheritedWidgetOfExactType<DetailDanmakuScope>()
        ?.controller;
    _accessibleNavigation = MediaQuery.accessibleNavigationOf(context);
    _scheduleHide();
  }

  @override
  void didUpdateWidget(VideoPlayerControls old) {
    super.didUpdateWidget(old);
    // A package update or a part without a track can remove the builder
    // while the drawer is open. Release the back handler and popup lock too.
    if (_drawerOpen &&
        (widget.danmakuSettingsBuilder == null ||
            old.media.id != widget.media.id ||
            old.player != player)) {
      _drawerOpen = false;
      _popup = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_popup) _popupChanged(false);
      });
    }
    if (identical(old.flow?.menu?._owner, this)) old.flow?.menu?._owner = null;
    widget.flow?.menu?._owner = this;
    if (old.player != player) {
      _restoreSpeed(old.player);
      _resetWindow();
      old.player.removeListener(_changed);
      player.addListener(_changed);
      _wasPlaying = false;
      _position = null;
      _drawerOpen = false;
    }
    if (old.fullscreen != widget.fullscreen || old.active != widget.active) {
      _restoreSpeed();
      _resetWindow();
      _locked = false;
      if (_drawerOpen) {
        _drawerOpen = false;
        _popupChanged(false);
      }
      _setVisible(true);
    }
  }

  void _changed() {
    if (!mounted) return;
    final playing = player.value?.isPlaying == true;
    if (!playing || player.loading || player.error != null) _restoreSpeed();
    if (playing != _wasPlaying) {
      _wasPlaying = playing;
      if (playing) {
        _scheduleHide();
      } else {
        _setVisible(true);
      }
    }
    if (player.error != null) {
      _locked = false;
      _setVisible(true);
    }
    setState(() {});
  }

  void _scheduleHide() {
    _hide?.cancel();
    if (_visible &&
        !_popup &&
        !_dragging &&
        !_skipping &&
        _heldSpeed == null &&
        !_accessibleNavigation &&
        (_locked || player.value?.isPlaying == true)) {
      _hide = Timer(const Duration(seconds: 3), () => _setVisible(false));
    }
  }

  void _setVisible(bool visible) {
    _hide?.cancel();
    if (!mounted) return;
    if (_visible != visible) {
      setState(() => _visible = visible);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _visible == visible) {
          widget.onControlsChanged?.call(visible);
        }
      });
    }
    if (visible) _scheduleHide();
  }

  void _popupChanged(bool value) {
    _popup = value;
    widget.onPopupChanged?.call(value);
    _scheduleHide();
  }

  void _setDrawerOpen(bool open) {
    if (_drawerOpen == open) return;
    setState(() => _drawerOpen = open);
    _popupChanged(open);
  }

  void _openDanmakuSettings() {
    if (widget.fullscreen && widget.danmakuSettingsBuilder != null) {
      _setDrawerOpen(!_drawerOpen);
    } else {
      widget.onDanmakuSettings?.call();
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    _hide?.cancel();
    try {
      await action();
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
    if (mounted) _scheduleHide();
  }

  Future<void> _toggle({bool pulse = false}) {
    final playing = player.value?.isPlaying == true;
    unawaited(WowHaptics.lightImpact());
    if (pulse && mounted) {
      _togglePulseTimer?.cancel();
      setState(() {
        _togglePulseIcon = playing
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded;
      });
      _togglePulseTimer = Timer(const Duration(milliseconds: 420), () {
        if (mounted) setState(() => _togglePulseIcon = null);
      });
    }
    widget.onPlaybackIntent?.call(!playing);
    return _perform(playing ? player.pause : player.start);
  }

  void _holdSpeed(LongPressStartDetails details) {
    if (!widget.active || _locked || player.value?.isPlaying != true) return;
    _hide?.cancel();
    _holdStartX = details.localPosition.dx;
    final speed = widget.longPressSpeed;
    setState(() {
      _heldSpeed = player.rate;
      _activeHoldSpeed = speed;
    });
    unawaited(WowHaptics.selectionClick());
    unawaited(_perform(() => player.setSpeed(speed)));
  }

  void _updateHoldSpeed(LongPressMoveUpdateDetails details) {
    if (_heldSpeed == null || _holdStartX == null) return;
    final dx = details.localPosition.dx - _holdStartX!;
    final base = widget.longPressSpeed;
    final target = dx < -48
        ? (base > 1.5 ? 1.5 : 1.25)
        : dx > 48
        ? (base < 3.0 ? 3.0 : 3.5)
        : base;
    if (target == _activeHoldSpeed) return;
    setState(() => _activeHoldSpeed = target);
    unawaited(WowHaptics.selectionClick());
    unawaited(_perform(() => player.setSpeed(target)));
  }

  void _restoreSpeed([VideoPlaybackController? previous]) {
    final speed = _heldSpeed;
    if (speed == null) return;
    _heldSpeed = null;
    _activeHoldSpeed = null;
    _holdStartX = null;
    if (mounted) setState(() {});
    unawaited(_perform(() => (previous ?? player).setSpeed(speed)));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _restoreSpeed();
      _resetWindow();
      _hide?.cancel();
    }
  }

  void _verticalStart(DragStartDetails details) {
    final size = context.size;
    if (size == null) return;
    _gestureOrigin = details.localPosition;
    _verticalDragPixels = 0;
    if (!widget.fullscreen) {
      if (widget.detailControls && player.firstFrameReady) {
        _verticalActive = true;
        _verticalFullscreenGesture = true;
      }
      return;
    }
    final ratio = size.width > 0 ? details.localPosition.dx / size.width : 0.5;
    if (ratio >= 0.38 && ratio <= 0.62) {
      _verticalActive = true;
      _verticalFullscreenGesture = true;
      return;
    }
    if (details.localPosition.dx >= size.width / 2 &&
        (widget.media.loop || widget.media.hasAudio == false)) {
      return;
    }
    _verticalActive = true;
    _verticalFullscreenGesture = false;
    _verticalBrightness = details.localPosition.dx < size.width / 2;
    _verticalDelta = 0;
    _hide?.cancel();
    _feedbackTimer?.cancel();
    setState(() => _dragging = true);
    final epoch = ++_windowEpoch;
    _verticalBase = _verticalBrightness
        ? null
        : player.muted
        ? 0
        : player.volume;
    if (_verticalBrightness) {
      unawaited(
        _perform(() async {
          final value = await VideoWindow.brightness();
          if (!mounted || epoch != _windowEpoch) return;
          _verticalBase = value;
          _applyVertical();
        }),
      );
    }
  }

  void _verticalUpdate(DragUpdateDetails details) {
    if (!_verticalActive) return;
    _verticalDragPixels = details.localPosition.dy - _gestureOrigin.dy;
    if (_verticalFullscreenGesture) return;
    _verticalDelta =
        (_gestureOrigin.dy - details.localPosition.dy) / context.size!.height;
    _applyVertical();
  }

  void _applyVertical() {
    if (_verticalBase == null) return;
    final value = (_verticalBase! + _verticalDelta).clamp(0.0, 1.0);
    final label = ht(
      _verticalBrightness ? 'hPlayerBrightness' : 'hPlayerVolume',
    );
    setState(() {
      _feedbackValue = value;
      _feedbackIsBrightness = _verticalBrightness;
      _feedback = '$label ${(value * 100).round()}%';
    });
    if (_verticalBrightness) {
      _windowChanged = true;
      unawaited(_perform(() => VideoWindow.setBrightness(value)));
    } else {
      unawaited(_perform(() => player.setVolume(value)));
    }
  }

  void _verticalEnd() {
    if (!_verticalActive || _disposing) return;
    final fullscreenGesture = _verticalFullscreenGesture;
    final dragPixels = _verticalDragPixels;
    _verticalActive = false;
    _verticalFullscreenGesture = false;
    _verticalDragPixels = 0;
    if (fullscreenGesture) {
      if (!widget.fullscreen && dragPixels < -56) {
        widget.onFullscreen();
      } else if (widget.fullscreen && dragPixels > 56) {
        widget.onFullscreen();
      }
      return;
    }
    _windowEpoch++;
    _verticalBase = null;
    setState(() => _dragging = false);
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) {
        setState(() {
          _feedback = null;
          _feedbackValue = null;
        });
      }
    });
    _scheduleHide();
  }

  void _resetWindow() {
    _seekEpoch++;
    _horizontalActive = false;
    _verticalActive = false;
    _verticalFullscreenGesture = false;
    _verticalDragPixels = 0;
    _dragging = false;
    _skipping = false;
    _position = null;
    _feedback = null;
    _feedbackValue = null;
    _feedbackTimer?.cancel();
    _windowEpoch++;
    _verticalBase = null;
    if (_windowChanged) {
      _windowChanged = false;
      unawaited(_perform(VideoWindow.resetBrightness));
    }
  }

  bool get _canSeek =>
      widget.active &&
      !_skipping &&
      !player.loading &&
      player.error == null &&
      player.seekable &&
      player.value?.isInitialized == true &&
      player.value!.duration > Duration.zero;

  Future<void> _skip(int seconds) async {
    if (!_canSeek || _locked || _dragging) return;
    unawaited(WowHaptics.lightImpact());
    final target = player.value!.position + Duration(seconds: seconds);
    final epoch = ++_seekEpoch;
    setState(() => _skipping = true);
    _setVisible(true);
    await _perform(() => player.seek(target));
    if (mounted && epoch == _seekEpoch) {
      setState(() => _skipping = false);
      _scheduleHide();
    }
  }

  Widget _skipButton({required bool forward}) => WowPressScale(
    enabled: _canSeek && !_dragging,
    child: IconButton(
      tooltip: ht(forward ? 'hPlayerForward10' : 'hPlayerBack10'),
      style: IconButton.styleFrom(
        backgroundColor: const Color(0x9E14161A),
        foregroundColor: Colors.white,
        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        minimumSize: const Size.square(48),
      ),
      icon: Icon(forward ? Icons.forward_10 : Icons.replay_10, size: 24),
      onPressed: _canSeek && !_dragging
          ? () => _skip(
              forward ? widget.seekStepSeconds : -widget.seekStepSeconds,
            )
          : null,
    ),
  );

  bool get _canHorizontalSeek =>
      _canSeek &&
      (widget.fullscreen ||
          (widget.detailControls && widget.onHorizontalSwipe == null));

  void _horizontalStart(DragStartDetails details) {
    _horizontalActive = true;
    _gestureOrigin = details.localPosition;
    _horizontalDrag = 0;
    if (_canHorizontalSeek) {
      _seekStart = player.value!.position.inMilliseconds.toDouble();
      _seekEpoch++;
      _hide?.cancel();
      setState(() {
        _position = _seekStart;
        _dragging = true;
      });
    }
  }

  void _horizontalUpdate(DragUpdateDetails details) {
    _horizontalDrag = details.localPosition.dx - _gestureOrigin.dx;
    if (_canHorizontalSeek) {
      final duration = player.value!.duration.inMilliseconds.toDouble();
      final width = context.size!.width;
      setState(
        () => _position =
            (_seekStart + _horizontalDrag / width * math.min(duration, 120000))
                .clamp(0, duration),
      );
    }
  }

  Future<void> _horizontalEnd(DragEndDetails _) async {
    if (!_horizontalActive || _disposing) return;
    _horizontalActive = false;
    final distance = _horizontalDrag;
    _horizontalDrag = 0;
    if (_canHorizontalSeek && _position != null) {
      final epoch = _seekEpoch;
      final target = Duration(milliseconds: _position!.toInt());
      await _perform(() => player.seek(target));
      if (mounted && epoch == _seekEpoch) {
        setState(() {
          _position = null;
          _dragging = false;
        });
        _scheduleHide();
      }
    } else if (!widget.fullscreen && distance.abs() > 120) {
      widget.onHorizontalSwipe?.call(distance < 0 ? 1 : -1);
    }
  }

  void _cancelDrag() {
    if (!_horizontalActive || _disposing) return;
    _horizontalActive = false;
    _seekEpoch++;
    setState(() {
      _position = null;
      _dragging = false;
    });
    _scheduleHide();
  }

  bool get _hasDanmakuButton => widget.fullscreen
      ? widget.danmakuSettingsBuilder != null
      : widget.detailControls && widget.onDanmakuSettings != null;

  Widget _options() {
    // Compact players still need the menu for settings without a direct control.
    final entries = widget.compact ? null : _menuEntries();
    if (entries != null && entries.isEmpty) return const SizedBox.shrink();
    final label = ht('hPlaybackOptions79');
    return IconButton(
      key: const ValueKey('video-options-button'),
      tooltip: label,
      onPressed: widget.active
          ? () => _showOptions(label, entries ?? _menuEntries())
          : null,
      icon: Icon(
        widget.detailControls ? Icons.settings_outlined : Icons.more_vert,
      ),
      style: widget.compact
          ? IconButton.styleFrom(backgroundColor: Colors.black54)
          : null,
    );
  }

  Future<void> _showOptions(
    String title,
    List<PopupMenuEntry<String>> entries,
  ) async {
    if (_popup || entries.isEmpty) return;
    final owner = player;
    _popupChanged(true);
    final panel = galleryPlayerPanel<String>(
      context,
      (panelContext) => Column(
        key: const ValueKey('video-options-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(
              title,
              style: Theme.of(panelContext).textTheme.titleMedium,
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              child: Semantics(
                role: SemanticsRole.menu,
                container: true,
                explicitChildNodes: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: entries,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    final action = await Navigator.of(context).push(panel);
    if (action == 'change-mode') await panel.completed;
    // Detail save owns its popup interval until the following sheet closes.
    if (!mounted || action == _detailSaveAction) return;
    _popupChanged(false);
    if (!widget.active || !identical(owner, player) || action == null) return;
    await _perform(() async {
      if (action.startsWith('variant:')) {
        final id = action.substring(8);
        if (player.variantId != id) await player.switchVersion(id);
      }
      if (action == 'queue') await widget.onQueue?.call();
      if (action == 'sleep') await widget.onSleep?.call();
      if (action == 'listen') widget.onListening?.call();
      if (action == 'feed') widget.onOpenFeed?.call();
      if (action == 'change-mode') widget.flow?.changeMode();
      if (action == 'detail') widget.onDetails?.call();
      if (action == 'parts') await widget.onEpisodes?.call();
      if (action == 'crop') setState(() => _crop = !_crop);
      if (action == 'save') await widget.onSave?.call(player.variantId);
      if (action == 'wallpaper') await widget.onWallpaper?.call();
      if (action == 'wallpaper-queue') {
        await widget.onWallpaperQueue?.call();
      }
      if (action == 'formats') await widget.onFormats?.call();
      if (action == 'subtitles') await widget.onSubtitles?.call();
      if (action == 'mini-player') await widget.onMiniPlayer?.call();
      if (action == 'pip') await widget.onPictureInPicture?.call();
      if (action == 'auto-pip') {
        await widget.onToggleAutoPictureInPicture?.call();
      }
      if (action == 'mute') {
        final nextMuted = !player.muted;
        await player.setMuted(nextMuted);
        widget.onMutedChanged?.call(nextMuted);
      }
      if (action == 'community-segments') {
        widget.onCommunitySegments?.call();
      }
      if (action == 'danmaku-settings') {
        _openDanmakuSettings();
      }
      if (action.startsWith('speed:')) {
        final speed = double.parse(action.substring(6));
        await player.setSpeed(speed);
        widget.onSpeedChanged?.call(speed);
      }
    });
  }

  Widget _actionLabel(IconData icon, String label) => Row(
    children: [
      Icon(icon, size: 22),
      const SizedBox(width: 18),
      Expanded(child: Text(label)),
    ],
  );

  List<PopupMenuEntry<String>> _menuEntries() => [
    if (widget.onQueue != null)
      PopupMenuItem(
        value: 'queue',
        child: _actionLabel(Icons.queue_music_rounded, '播放队列'),
      ),
    if (widget.onSleep != null)
      PopupMenuItem(
        value: 'sleep',
        child: _actionLabel(
          Icons.bedtime_outlined,
          widget.sleepLabel ?? '定时停播',
        ),
      ),
    if (widget.onListening != null)
      CheckedPopupMenuItem(
        value: 'listen',
        checked: widget.listening,
        child: const Text('后台续听'),
      ),
    if (widget.onOpenFeed != null)
      PopupMenuItem(
        value: 'feed',
        child: _actionLabel(Icons.swipe_vertical_rounded, ht('hFlowSwipe')),
      ),
    if (widget.flow case final flow? when !flow.regular) ...[
      if (flow.canFilter) ...[
        PopupMenuItem(enabled: false, child: Text(ht('hFlowRange'))),
        for (final portrait in [true, false])
          CheckedPopupMenuItem(
            value: portrait == flow.portrait ? 'current-mode' : 'change-mode',
            enabled: !flow.loading,
            checked: portrait == flow.portrait,
            child: Text(ht(portrait ? 'hFlowPortrait' : 'hFlowAll')),
          ),
      ],
      if (!_isVertical)
        PopupMenuItem(
          value: 'detail',
          child: _actionLabel(Icons.article_outlined, ht('hFlowDetails')),
        ),
      CheckedPopupMenuItem(
        value: 'crop',
        checked: _crop,
        child: Text(ht('hFlowCrop')),
      ),
    ],
    if (widget.flow != null && widget.onEpisodes != null)
      PopupMenuItem(
        value: 'parts',
        child: _actionLabel(Icons.playlist_play, ht('hFlowEpisode')),
      ),
    if (widget.pageLabel != null)
      PopupMenuItem(enabled: false, child: Text(widget.pageLabel!)),
    if (!player.seekable)
      PopupMenuItem(
        enabled: false,
        child: Text(ht('hTheServerDoesNotSupportSeekingIn206')),
      ),
    for (final variant
        in !widget.fullscreen && widget.onFormats == null
            ? widget.media.playableVariants
            : <SourceMediaVariant>[])
      CheckedPopupMenuItem(
        value: 'variant:${variant.id}',
        checked: player.variantId == variant.id,
        child: Text(variant.label),
      ),
    if (widget.compact &&
        !widget.detailControls &&
        !widget.media.loop &&
        widget.media.hasAudio != false)
      PopupMenuItem(
        value: 'mute',
        child: _actionLabel(
          player.muted ? Icons.volume_up_outlined : Icons.volume_off_outlined,
          player.muted ? ht('hUnmute294') : ht('hMute288'),
        ),
      ),
    if (widget.onCommunitySegments != null)
      CheckedPopupMenuItem(
        value: 'community-segments',
        checked: widget.communitySegmentsEnabled,
        child: Text(ht('hCommunitySegments')),
      ),
    if (!_hasDanmakuButton &&
        (widget.danmakuSettingsBuilder != null ||
            widget.onDanmakuSettings != null))
      PopupMenuItem(
        value: 'danmaku-settings',
        child: _actionLabel(Icons.tune, ht('hVideoDanmakuGroup')),
      ),
    if (widget.flow != null || widget.compact && !widget.detailControls)
      for (final speed in const [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
        CheckedPopupMenuItem(
          value: 'speed:$speed',
          checked: player.rate == speed,
          child: Text('${ht('hPlayerSpeed')} ${_speedText(speed)}×'),
        ),
    if (widget.compact && widget.detailControls && widget.onFormats != null)
      PopupMenuItem(
        value: 'formats',
        child: _actionLabel(
          Icons.high_quality_outlined,
          ht('hMediaFormatsTitle'),
        ),
      ),
    if (!widget.fullscreen && widget.onSubtitles != null)
      PopupMenuItem(
        value: 'subtitles',
        child: _actionLabel(Icons.subtitles_outlined, ht('hPlayerSubtitles')),
      ),
    if (widget.onMiniPlayer != null)
      PopupMenuItem(
        value: 'mini-player',
        child: _actionLabel(
          Icons.open_in_new_outlined,
          ht('hPlayerMiniWindow'),
        ),
      ),
    if (widget.onPictureInPicture != null)
      PopupMenuItem(
        value: 'pip',
        child: _actionLabel(
          Icons.picture_in_picture_alt_outlined,
          ht('hPlayerPictureInPicture'),
        ),
      ),
    if (widget.onToggleAutoPictureInPicture != null)
      CheckedPopupMenuItem(
        value: 'auto-pip',
        checked: widget.autoPictureInPicture == true,
        child: Text(ht('hPlayerAutoPictureInPicture')),
      ),
    if (widget.onSave != null &&
        (widget.saveLabel != null ||
            widget.media.hasFormatCatalog && widget.onFormats != null ||
            widget.media.variants
                .map(SourceMediaVariant.fromJson)
                .any((v) => v.downloadable && v.id == player.variantId)))
      _saveOption(),
    if (widget.onWallpaper != null)
      PopupMenuItem(
        value: 'wallpaper',
        child: _actionLabel(Icons.wallpaper_outlined, ht('hWallpaperSet')),
      ),
    if (widget.onWallpaperQueue != null)
      PopupMenuItem(
        value: 'wallpaper-queue',
        child: _actionLabel(
          Icons.playlist_add_outlined,
          ht('hWallpaperQueueAdd'),
        ),
      ),
  ];

  PopupMenuItem<String> _saveOption() {
    final label = widget.saveLabel;
    if (label == null) {
      return PopupMenuItem(
        value: 'save',
        child: _actionLabel(Icons.download_outlined, ht('hSaveCurrentVideo46')),
      );
    }
    final menuPlayer = player;
    return PopupMenuItem(
      value: _detailSaveAction,
      child: _actionLabel(Icons.download_outlined, label),
      // The options button may disappear during a detail rebuild while its
      // menu remains open. The menu item owns this handoff to the save sheet.
      onTap: () {
        if (!mounted) return;
        final save = widget.onSave;
        if (!widget.active || !identical(player, menuPlayer) || save == null) {
          _popupChanged(false);
          return;
        }
        unawaited(
          _perform(() async {
            try {
              await save(menuPlayer.variantId);
            } finally {
              if (mounted) _popupChanged(false);
            }
          }),
        );
      },
    );
  }

  bool _crop = false;
  void _selectSpeed(double speed) {
    _popupChanged(false);
    if (!widget.active) return;
    unawaited(
      _perform(() async {
        await player.setSpeed(speed);
        widget.onSpeedChanged?.call(speed);
      }),
    );
  }

  List<PopupMenuEntry<double>> _speedItems(BuildContext context) => [
    for (final speed in const [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0])
      CheckedPopupMenuItem(
        value: speed,
        checked: player.rate == speed,
        child: Text(ht('hText12', [_speedText(speed)])),
      ),
  ];

  Widget _speed({bool icon = false}) => PopupMenuButton<double>(
    enabled: widget.active,
    tooltip: ht('hPlayerSpeed'),
    onOpened: () => _popupChanged(true),
    onCanceled: () => _popupChanged(false),
    onSelected: (speed) {
      unawaited(WowHaptics.selectionClick());
      _selectSpeed(speed);
    },
    itemBuilder: _speedItems,
    icon: icon ? const Icon(Icons.speed_rounded) : null,
    child: icon
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: player.rate != 1.0
                      ? Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.22)
                      : Colors.white.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: player.rate != 1.0
                        ? Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: 0.55)
                        : Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Text(
                  '${_speedText(player.rate)}×',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: player.rate != 1.0
                        ? Theme.of(context).colorScheme.primary
                        : Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
  );

  String _speedText(double speed) =>
      HostStrings.decimal(speed, speed * 10 % 1 == 0 ? 1 : 2);

  Widget _formatButton() => TextButton(
    key: const ValueKey('video-format-button'),
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 6),
    ),
    onPressed: widget.active && !player.loading
        ? () {
            unawaited(WowHaptics.selectionClick());
            _perform(widget.onFormats!);
          }
        : null,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Text(
        widget.qualityLabel ?? ht('hMediaFormatsTitle'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    ),
  );

  Widget _danmakuButton({bool inTabs = false}) {
    final canOpenSettings =
        widget.active &&
        player.firstFrameReady &&
        (widget.danmakuSettingsBuilder != null ||
            widget.onDanmakuSettings != null);
    final button = IconButton(
      tooltip: ht(widget.danmakuEnabled ? 'hDanmakuHide' : 'hDanmakuShow'),
      isSelected: widget.danmakuEnabled,
      icon: _DanmakuIcon(enabled: widget.danmakuEnabled, inTabs: inTabs),
      onPressed: widget.active && player.firstFrameReady
          ? () {
              unawaited(WowHaptics.selectionClick());
              widget.onDanmaku?.call();
            }
          : null,
    );
    if (!canOpenSettings) return button;
    return GestureDetector(onLongPress: _openDanmakuSettings, child: button);
  }

  Widget _danmakuSettingsButton({bool inTabs = false}) {
    final ready = widget.active && player.firstFrameReady;
    return WowPressScale(
      enabled: ready,
      child: IconButton(
        key: const ValueKey('danmaku-settings-button'),
        tooltip: ht('hVideoDanmakuGroup'),
        icon: _DanmakuIcon(settings: true, inTabs: inTabs),
        onPressed: ready
            ? () {
                unawaited(WowHaptics.selectionClick());
                _openDanmakuSettings();
              }
            : null,
      ),
    );
  }

  Widget _fullscreenBar(Widget clock, List<Widget> tools) {
    return LayoutBuilder(
      builder: (context, box) {
        // A second row would cover the centre control in short landscape.
        final wide = box.maxWidth >= 480;
        final icons =
            MediaQuery.textScalerOf(context).scale(14) > 19 ||
            (wide && box.maxWidth < 680) ||
            (!wide &&
                box.maxWidth < 336 &&
                HostStrings.locale.languageCode != 'zh');
        Widget action(
          String label,
          IconData icon,
          Future<void> Function() callback, {
          bool selected = false,
          Key? key,
        }) {
          final pressed = widget.active ? () => _perform(callback) : null;
          if (icons) {
            return IconButton(
              key: key,
              tooltip: label,
              isSelected: selected,
              onPressed: pressed,
              icon: Icon(icon),
              color: selected ? Colors.lightBlueAccent : Colors.white,
            );
          }
          return TextButton(
            key: key,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: selected ? Colors.lightBlueAccent : Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            onPressed: pressed,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: selected
                    ? Colors.lightBlueAccent.withValues(alpha: 0.18)
                    : Colors.white.withValues(alpha: 0.11),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected
                      ? Colors.lightBlueAccent.withValues(alpha: 0.5)
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        }

        final variants = widget.media.playableVariants;
        final selected = variants
            .where((v) => v.id == player.variantId)
            .firstOrNull;
        final quality = widget.qualityLabel ?? selected?.label;
        final settings = <Widget>[
          _speed(icon: icons),
          if (widget.onSubtitles case final subtitles?)
            action(
              ht('hPlayerSubtitles'),
              Icons.subtitles_outlined,
              subtitles,
              selected: widget.subtitlesEnabled,
              key: const ValueKey('video-subtitles-button'),
            ),
          if (widget.onEpisodes case final episodes?)
            action(ht('hVideoEpisodes'), Icons.playlist_play_rounded, () async {
              // The drawer covers the route but the current video stays active.
              _popupChanged(true);
              try {
                await episodes();
              } finally {
                if (mounted) _popupChanged(false);
              }
            }, key: const ValueKey('video-episodes-button')),
          if (widget.onFormats != null)
            if (quality != null && !icons)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 100),
                child: _formatButton(),
              )
            else
              IconButton(
                key: const ValueKey('video-format-button'),
                tooltip: quality ?? ht('hMediaFormatsTitle'),
                icon: const Icon(Icons.high_quality_outlined),
                onPressed: widget.active && !player.loading
                    ? () => _perform(widget.onFormats!)
                    : null,
              )
          else if (variants.length > 1)
            Tooltip(
              message: ht('hMediaFormatsTitle'),
              child: TextButton(
                key: const ValueKey('video-format-button'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: Colors.white,
                ),
                onPressed: widget.active && !player.loading
                    ? () => _showOptions(ht('hMediaFormatsTitle'), [
                        for (final variant in variants)
                          CheckedPopupMenuItem(
                            value: 'variant:${variant.id}',
                            checked: variant.id == player.variantId,
                            child: Text(variant.label),
                          ),
                      ])
                    : null,
                child: icons || quality == null
                    ? const Icon(Icons.high_quality_outlined)
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 80),
                        child: Text(
                          quality,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
              ),
            ),
        ];
        final row = Row(
          children: [
            Expanded(child: clock),
            ...tools,
            if (wide) ...settings,
          ],
        );
        if (wide) return row;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row,
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final setting in settings) Flexible(child: setting),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _compactBar({
    required bool canFullscreen,
    required Duration duration,
    required Duration position,
    required String playLabel,
  }) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0.0, 0.42, 1.0],
        colors: [Colors.transparent, Color(0x66000000), Color(0xCC000000)],
      ),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (duration > Duration.zero) _timeline(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              WowPressScale(
                enabled: canFullscreen && !player.loading,
                child: IconButton(
                  tooltip: playLabel,
                  icon: AnimatedSwitcher(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : WowDesignTokens.fastMotion,
                    transitionBuilder: (child, anim) => ScaleTransition(
                      scale: Tween(begin: 0.78, end: 1.0).animate(anim),
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: Icon(
                      player.completed
                          ? Icons.replay_rounded
                          : player.value?.isPlaying == true
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      key: ValueKey((
                        player.completed,
                        player.value?.isPlaying == true,
                      )),
                    ),
                  ),
                  onPressed: canFullscreen && !player.loading ? _toggle : null,
                ),
              ),
              Expanded(
                child: Text(
                  duration <= Duration.zero
                      ? ''
                      : '${videoTime(_position == null ? position : Duration(milliseconds: _position!.toInt()))} / ${videoTime(duration)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (_boundTabs == null) ...[
                if (widget.onDanmaku != null) _danmakuButton(),
                if (_hasDanmakuButton) _danmakuSettingsButton(),
              ],
              if (widget.onFormats != null && !widget.detailControls)
                Flexible(child: _formatButton()),
              WowPressScale(
                enabled: canFullscreen,
                child: IconButton(
                  tooltip: ht('hPlayFullscreen407'),
                  icon: const Icon(Icons.fullscreen),
                  onPressed: canFullscreen
                      ? () {
                          unawaited(WowHaptics.selectionClick());
                          widget.onFullscreen();
                        }
                      : null,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _timeline() {
    final value = player.value;
    final max = (value?.duration.inMilliseconds ?? 0).toDouble();
    final enabled = _canSeek;
    final buffered = value?.buffered.lastOrNull?.end.inMilliseconds.toDouble();
    final accent = Theme.of(context).colorScheme.primary;
    final trackHeight = _dragging ? 5.0 : 3.0;
    final thumbRadius = _dragging ? 8.0 : 5.5;
    void start(double _) {
      _seekEpoch++;
      setState(() => _dragging = true);
      _hide?.cancel();
    }

    void preview(double value) => setState(() => _position = value);
    void stopPreview() {
      setState(() {
        _position = null;
        _dragging = false;
      });
      _scheduleHide();
    }

    Future<void> seek(double value) async {
      final epoch = _seekEpoch;
      await _perform(() => player.seek(Duration(milliseconds: value.toInt())));
      if (mounted && epoch == _seekEpoch) stopPreview();
    }

    final slider = InertialScrub(
      enabled: enabled,
      target: (player, max),
      inset: 12,
      tick: (fraction) => (fraction * max / 5000).floor(),
      onStart: () => start(0),
      onPreview: (fraction) => preview(fraction * max),
      onCommit: (fraction) => seek(fraction * max),
      onCancel: stopPreview,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: trackHeight,
          activeTrackColor: accent,
          inactiveTrackColor: Colors.white24,
          secondaryActiveTrackColor: Colors.white54,
          thumbColor: Colors.white,
          overlayColor: accent.withValues(alpha: 0.24),
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: thumbRadius,
            elevation: _dragging ? 4 : 1.5,
            pressedElevation: 6,
          ),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        ),
        child: Slider(
          secondaryTrackValue: buffered?.clamp(0, max > 0 ? max : 1),
          semanticFormatterCallback: (v) =>
              '${videoTime(Duration(milliseconds: v.toInt()))} / ${videoTime(value?.duration ?? Duration.zero)}',
          value: (_position ?? value?.position.inMilliseconds.toDouble() ?? 0)
              .clamp(0, max > 0 ? max : 1),
          max: max > 0 ? max : 1,
          onChangeStart: enabled ? start : null,
          onChanged: enabled ? preview : null,
          onChangeEnd: enabled ? seek : null,
        ),
      ),
    );
    if (widget.timelineSegments.isEmpty || max <= 0) return slider;
    return Stack(
      alignment: Alignment.center,
      children: [
        slider,
        Positioned.fill(
          child: IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: CustomPaint(
                key: const ValueKey('timeline-segment-markers'),
                painter: _TimelineSegmentsPainter(
                  segments: widget.timelineSegments,
                  durationMs: max,
                  trackHeight: trackHeight,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final child = Semantics(
      container: true,
      explicitChildNodes: true,
      child: widget.flow == null || widget.flow!.regular
          ? _buildControls(context)
          : _flowControls(widget.flow!),
    );
    if (!widget.fullscreen || !_drawerOpen) return child;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _drawerOpen) _setDrawerOpen(false);
      },
      child: child,
    );
  }

  Widget _buildControls(BuildContext context) {
    HostStrings.bind(context);
    final value = player.value;
    final completed = player.completed;
    final engine = player.engine;
    final frameReady = player.firstFrameReady;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : WowDesignTokens.fastMotion;
    final controlsVisible = (_visible || player.error != null) && !_locked;
    _bindTabs(
      widget.compact &&
              widget.detailControls &&
              !widget.fullscreen &&
              widget.onDanmaku != null
          ? _tabs
          : null,
    );
    final busy = player.showProgress;
    final label = completed
        ? ht('hPlayerReplay')
        : value?.isPlaying == true
        ? ht('hPause618')
        : ht('hPlay75');
    final accent = Theme.of(context).colorScheme.primary;
    return Theme(
      data: ThemeData.dark().copyWith(
        sliderTheme: SliderThemeData(
          activeTrackColor: accent,
          thumbColor: accent,
          inactiveTrackColor: Colors.white24,
          secondaryActiveTrackColor: Colors.white54,
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            minimumSize: const Size.square(48),
          ),
        ),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(color: Colors.white, fontSize: 14),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              label: widget.compact && !controlsVisible ? label : null,
              onTap:
                  widget.compact &&
                      !controlsVisible &&
                      widget.active &&
                      frameReady &&
                      !busy
                  ? _toggle
                  : null,
              child: GestureDetector(
                excludeFromSemantics: widget.compact,
                key: const ValueKey('video-gesture-surface'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onTap: !widget.active && widget.onActivate != null
                    ? widget.onActivate
                    : () => _setVisible(!_visible),
                onDoubleTap: widget.active && !_locked
                    ? () => _toggle(pulse: true)
                    : null,
                onLongPressStart:
                    !_locked && (!widget.compact || widget.detailControls)
                    ? _holdSpeed
                    : null,
                onLongPressMoveUpdate:
                    !_locked && (!widget.compact || widget.detailControls)
                    ? _updateHoldSpeed
                    : null,
                onLongPressEnd: !_locked ? (_) => _restoreSpeed() : null,
                onLongPressCancel: _restoreSpeed,
                onVerticalDragStart:
                    !_locked &&
                        widget.active &&
                        (widget.fullscreen || widget.detailControls)
                    ? _verticalStart
                    : null,
                onVerticalDragUpdate:
                    !_locked &&
                        widget.active &&
                        (widget.fullscreen || widget.detailControls)
                    ? _verticalUpdate
                    : null,
                onVerticalDragEnd:
                    !_locked &&
                        widget.active &&
                        (widget.fullscreen || widget.detailControls)
                    ? (_) => _verticalEnd()
                    : null,
                onVerticalDragCancel:
                    !_locked &&
                        widget.active &&
                        (widget.fullscreen || widget.detailControls)
                    ? _verticalEnd
                    : null,
                onHorizontalDragStart:
                    !_locked &&
                        (_canHorizontalSeek ||
                            (!widget.fullscreen &&
                                widget.onHorizontalSwipe != null))
                    ? _horizontalStart
                    : null,
                onHorizontalDragUpdate:
                    !_locked &&
                        (_canHorizontalSeek ||
                            (!widget.fullscreen &&
                                widget.onHorizontalSwipe != null))
                    ? _horizontalUpdate
                    : null,
                onHorizontalDragEnd:
                    !_locked &&
                        (_canHorizontalSeek ||
                            (!widget.fullscreen &&
                                widget.onHorizontalSwipe != null))
                    ? _horizontalEnd
                    : null,
                onHorizontalDragCancel:
                    !_locked &&
                        (_canHorizontalSeek ||
                            (!widget.fullscreen &&
                                widget.onHorizontalSwipe != null))
                    ? _cancelDrag
                    : null,
                child: ColoredBox(
                  color: Colors.black,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (player.videoSizeReady &&
                          value != null &&
                          engine != null)
                        Center(
                          child: AspectRatio(
                            key: widget.videoKey,
                            aspectRatio: value.aspectRatio,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (widget.showVideoOutput) ...[
                                  engine.view,
                                  if (widget.overlay case final overlay?)
                                    IgnorePointer(child: overlay),
                                ],
                              ],
                            ),
                          ),
                        ),
                      if (widget.poster != null)
                        IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: frameReady ? 0 : 1,
                            duration: motion,
                            onEnd: frameReady && engine is NativeVideoEngine
                                ? engine.markCoverFadeCompleted
                                : null,
                            child: Center(child: widget.poster),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.compact && controlsVisible)
              Positioned(
                top: 4,
                right: 4,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.01, end: 1),
                  duration: motion,
                  curve: WowDesignTokens.outQuintEnter,
                  builder: (_, t, child) => Opacity(opacity: t, child: child),
                  child: _options(),
                ),
              ),
            if (widget.compact)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !controlsVisible,
                  child: ExcludeSemantics(
                    excluding: !controlsVisible,
                    child: AnimatedSlide(
                      offset: controlsVisible
                          ? Offset.zero
                          : const Offset(0, 0.14),
                      duration: motion,
                      curve: WowDesignTokens.outQuintEnter,
                      child: AnimatedOpacity(
                        opacity: controlsVisible ? 1 : 0,
                        duration: motion,
                        curve: WowDesignTokens.outQuintEnter,
                        child: _compactBar(
                          canFullscreen: frameReady && widget.active,
                          duration: value?.duration ?? Duration.zero,
                          position: value?.position ?? Duration.zero,
                          playLabel: label,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else if (controlsVisible) ...[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.01, end: 1),
                  duration: motion,
                  curve: WowDesignTokens.outQuintEnter,
                  builder: (_, t, child) => Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, (1 - t) * -10),
                      child: child,
                    ),
                  ),
                  child: DecoratedBox(
                    key: const ValueKey('player-top-bar'),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.0, 0.52, 1.0],
                        colors: [
                          Color(0xC2000000),
                          Color(0x5A000000),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          top: 2,
                          bottom: 14,
                          left: 4,
                          right: 4,
                        ),
                        child: Row(
                          children: [
                            if (widget.flow?.regular == true)
                              const SizedBox(width: 48),
                            if (widget.onClose != null || widget.fullscreen)
                              WowPressScale(
                                child: IconButton(
                                  tooltip: widget.fullscreen
                                      ? ht('hExitFullscreen506')
                                      : ht('hCloseViewer223'),
                                  icon: const Icon(Icons.arrow_back),
                                  onPressed: () {
                                    unawaited(WowHaptics.selectionClick());
                                    if (widget.fullscreen) {
                                      widget.onFullscreen();
                                    } else {
                                      widget.onClose?.call();
                                    }
                                  },
                                ),
                              ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  widget.title,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.1,
                                    shadows: [
                                      Shadow(
                                        blurRadius: 6,
                                        color: Colors.black54,
                                      ),
                                    ],
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            if (widget.flow?.regular == true) _detailsButton(),
                            if (widget.fullscreen && widget.flow == null) ...[
                              if (widget.onDanmaku != null) _danmakuButton(),
                              if (_hasDanmakuButton) _danmakuSettingsButton(),
                            ],
                            if (widget.fullscreen)
                              WowPressScale(
                                child: IconButton(
                                  tooltip: ht('hPlayerLock'),
                                  icon: const Icon(Icons.lock_open_rounded),
                                  onPressed: () {
                                    unawaited(WowHaptics.lightImpact());
                                    setState(() => _locked = true);
                                    _setVisible(true);
                                  },
                                ),
                              ),
                            _options(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if ((!busy || value?.isPlaying == true) &&
                  player.error == null &&
                  !_dragging)
                Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.01, end: 1),
                    duration: motion,
                    curve: WowDesignTokens.outQuintEnter,
                    builder: (_, t, child) => Opacity(
                      opacity: t,
                      child: Transform.scale(
                        scale: 0.90 + 0.10 * t,
                        child: child,
                      ),
                    ),
                    child: Row(
                      key: const ValueKey('player-center-controls'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!widget.fullscreen && !widget.media.loop) ...[
                          _skipButton(forward: false),
                          const SizedBox(width: 18),
                        ],
                        WowPressScale(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.35),
                                  blurRadius: 16,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: IconButton.filledTonal(
                              tooltip: label,
                              iconSize: 36,
                              style: IconButton.styleFrom(
                                backgroundColor: const Color(0xB314161A),
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.22),
                                ),
                                minimumSize: const Size.square(66),
                              ),
                              onPressed: widget.active
                                  ? _toggle
                                  : widget.onActivate,
                              icon: AnimatedSwitcher(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : WowDesignTokens.fastMotion,
                                transitionBuilder: (child, anim) =>
                                    ScaleTransition(
                                      scale: Tween(
                                        begin: 0.72,
                                        end: 1.0,
                                      ).animate(anim),
                                      child: FadeTransition(
                                        opacity: anim,
                                        child: child,
                                      ),
                                    ),
                                child: Icon(
                                  completed
                                      ? Icons.replay_rounded
                                      : value?.isPlaying == true
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow,
                                  key: ValueKey((
                                    completed,
                                    value?.isPlaying == true,
                                  )),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!widget.fullscreen && !widget.media.loop) ...[
                          const SizedBox(width: 18),
                          _skipButton(forward: true),
                        ],
                      ],
                    ),
                  ),
                ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.01, end: 1),
                  duration: motion,
                  curve: WowDesignTokens.outQuintEnter,
                  builder: (_, t, child) => Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, (1 - t) * 10),
                      child: child,
                    ),
                  ),
                  child: DecoratedBox(
                    key: const ValueKey('player-bottom-bar'),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.0, 0.45, 1.0],
                        colors: [
                          Colors.transparent,
                          Color(0x66000000),
                          Color(0xD4000000),
                        ],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _timeline(),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Builder(
                                builder: (context) {
                                  final clock = Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Text(
                                      '${videoTime(Duration(milliseconds: (_position ?? value?.position.inMilliseconds ?? 0).toInt()))} / ${videoTime(value?.duration ?? Duration.zero)}',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  );
                                  final tools = <Widget>[
                                    if (!widget.media.loop &&
                                        widget.media.hasAudio != false)
                                      WowPressScale(
                                        child: IconButton(
                                          tooltip: player.muted
                                              ? ht('hUnmute294')
                                              : ht('hMute288'),
                                          icon: Icon(
                                            player.muted
                                                ? Icons.volume_off_rounded
                                                : Icons.volume_up_rounded,
                                          ),
                                          onPressed: () {
                                            unawaited(
                                              WowHaptics.selectionClick(),
                                            );
                                            _perform(() async {
                                              final nextMuted = !player.muted;
                                              await player.setMuted(nextMuted);
                                              widget.onMutedChanged?.call(
                                                nextMuted,
                                              );
                                            });
                                          },
                                        ),
                                      ),
                                    if (!widget.fullscreen ||
                                        widget.flow != null) ...[
                                      if (widget.onDanmaku != null)
                                        _danmakuButton(),
                                      if (_hasDanmakuButton)
                                        _danmakuSettingsButton(),
                                    ],
                                  ];
                                  if (widget.fullscreen) {
                                    return _fullscreenBar(clock, tools);
                                  }
                                  final actions = <Widget>[
                                    ...tools,
                                    if (widget.onFormats != null)
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 120,
                                        ),
                                        child: _formatButton(),
                                      ),
                                    _speed(),
                                    WowPressScale(
                                      enabled:
                                          widget.active &&
                                          value?.isInitialized == true &&
                                          value!.size.width > 0 &&
                                          value.size.height > 0,
                                      child: IconButton(
                                        tooltip: ht('hPlayFullscreen407'),
                                        icon: const Icon(Icons.fullscreen),
                                        onPressed:
                                            widget.active &&
                                                value?.isInitialized == true &&
                                                value!.size.width > 0 &&
                                                value.size.height > 0
                                            ? () {
                                                unawaited(
                                                  WowHaptics.selectionClick(),
                                                );
                                                widget.onFullscreen();
                                              }
                                            : null,
                                      ),
                                    ),
                                  ];
                                  // Measure the actual labels so large type and optional actions can wrap.
                                  return OverflowBar(
                                    alignment: MainAxisAlignment.spaceBetween,
                                    overflowAlignment: OverflowBarAlignment.end,
                                    children: [
                                      clock,
                                      Wrap(
                                        alignment: WrapAlignment.end,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: actions,
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (widget.communitySegments case final segments?)
              PositionedDirectional(
                top: MediaQuery.paddingOf(context).top + 48,
                start: 8,
                end: 8,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: segments(
                    controlsVisible,
                    widget.active && !_locked && !_dragging,
                    _popupChanged,
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: AnimatedSwitcher(
                duration: motion,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.86, end: 1.0).animate(anim),
                    child: child,
                  ),
                ),
                child: _locked && _visible
                    ? SafeArea(
                        key: const ValueKey('player-unlock-button'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: WowPressScale(
                            child: IconButton.filledTonal(
                              tooltip: ht('hPlayerUnlock'),
                              style: IconButton.styleFrom(
                                backgroundColor: const Color(0xB814161A),
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.2),
                                ),
                              ),
                              icon: const Icon(Icons.lock_rounded),
                              onPressed: () {
                                unawaited(WowHaptics.lightImpact());
                                setState(() => _locked = false);
                                _setVisible(true);
                              },
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
            if (!controlsVisible &&
                !_locked &&
                !_drawerOpen &&
                frameReady &&
                (value?.duration ?? Duration.zero) > Duration.zero)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: SizedBox(
                    key: const ValueKey('video-hairline-progress'),
                    height: 2,
                    child: LinearProgressIndicator(
                      value:
                          ((_position ??
                                      value!.position.inMilliseconds
                                          .toDouble()) /
                                  value!.duration.inMilliseconds)
                              .clamp(0.0, 1.0),
                      backgroundColor: Colors.white12,
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                ),
              ),
            Center(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : WowDesignTokens.fastMotion,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(
                      scale: Tween(begin: 0.78, end: 1.0).animate(anim),
                      child: child,
                    ),
                  ),
                  child: _togglePulseIcon != null && _position == null
                      ? Container(
                          key: const ValueKey('video-toggle-pulse-hud'),
                          width: 68,
                          height: 68,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xB814161A),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.24),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.32),
                                blurRadius: 16,
                              ),
                            ],
                          ),
                          child: Icon(
                            _togglePulseIcon,
                            size: 36,
                            color: Colors.white,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
            if (_position != null)
              Center(
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('video-seek-hud'),
                    decoration: BoxDecoration(
                      color: const Color(0xD6121418),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Builder(
                        builder: (_) {
                          final totalMs = value?.duration.inMilliseconds ?? 0;
                          final targetMs = _position!.toInt();
                          final baseMs = _horizontalActive
                              ? _seekStart.toInt()
                              : (value?.position.inMilliseconds ?? targetMs);
                          final deltaSec = ((targetMs - baseMs) / 1000).round();
                          final deltaText = deltaSec == 0
                              ? null
                              : '${deltaSec > 0 ? '+' : '-'}${videoTime(Duration(seconds: deltaSec.abs()))}';
                          final ratio = totalMs > 0
                              ? (targetMs / totalMs).clamp(0.0, 1.0)
                              : 0.0;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (deltaSec != 0) ...[
                                    Icon(
                                      deltaSec > 0
                                          ? Icons.fast_forward_rounded
                                          : Icons.fast_rewind_rounded,
                                      size: 18,
                                      color: accent,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    '${videoTime(Duration(milliseconds: targetMs))} / ${videoTime(value?.duration ?? Duration.zero)}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (deltaText != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  deltaText,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: accent,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                              if (totalMs > 0) ...[
                                const SizedBox(height: 8),
                                SizedBox(
                                  width: 148,
                                  height: 3.5,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: ratio,
                                      backgroundColor: Colors.white24,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            if (_heldSpeed != null)
              Positioned(
                top: widget.compact ? 12 : 56,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: DecoratedBox(
                      key: const ValueKey('video-hold-speed-hud'),
                      decoration: BoxDecoration(
                        color: const Color(0xCC121418),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.fast_forward_rounded,
                              size: 16,
                              color: accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${_speedText(_activeHoldSpeed ?? 2.0)}× · ${ht('hPlayerTemporarySpeed')}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_feedback != null)
              Center(
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('video-feedback-hud'),
                    decoration: BoxDecoration(
                      color: const Color(0xCC121418),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _feedbackIsBrightness
                                    ? Icons.brightness_6_rounded
                                    : (_feedbackValue ?? 0) <= 0.01
                                    ? Icons.volume_off_rounded
                                    : (_feedbackValue ?? 0) < 0.5
                                    ? Icons.volume_down_rounded
                                    : Icons.volume_up_rounded,
                                size: 18,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _feedback!,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                          if (_feedbackValue != null) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: 128,
                              height: 4,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: _feedbackValue!.clamp(0.0, 1.0),
                                  backgroundColor: Colors.white24,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    accent,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.fullscreen &&
                _drawerOpen &&
                widget.danmakuSettingsBuilder != null)
              Positioned.fill(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        key: const ValueKey('fullscreen-side-drawer-backdrop'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _setDrawerOpen(false),
                        child: const ColoredBox(color: Colors.black26),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragEnd: (details) {
                          if ((details.primaryVelocity ?? 0) > 320) {
                            _setDrawerOpen(false);
                          }
                        },
                        child: SizedBox(
                          key: const ValueKey('fullscreen-side-drawer'),
                          width: 296,
                          height: double.infinity,
                          child: ClipRect(
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                              child: DecoratedBox(
                                decoration: const BoxDecoration(
                                  color: Color(0xCC121418),
                                  border: Border(
                                    left: BorderSide(color: Colors.white12),
                                  ),
                                ),
                                child: SafeArea(
                                  left: false,
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: widget.danmakuSettingsBuilder!(
                                      () => _setDrawerOpen(false),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (busy && widget.showProgress) const GalleryProgress(),
            if (player.error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xD916181D),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 28,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          sourceError(player.errorObject ?? player.error!),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: DefaultTextStyle.of(context).style.color,
                              ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                backgroundColor: accent.withValues(alpha: 0.22),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: widget.active
                                  ? () {
                                      unawaited(WowHaptics.selectionClick());
                                      widget.onPlaybackIntent?.call(true);
                                      unawaited(_perform(player.start));
                                    }
                                  : widget.onActivate,
                              child: Text(ht('hRetry659')),
                            ),
                            if (widget.onFormats != null)
                              TextButton(
                                style: TextButton.styleFrom(
                                  backgroundColor: Colors.white.withValues(
                                    alpha: 0.1,
                                  ),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: widget.active
                                    ? () => _perform(widget.onFormats!)
                                    : null,
                                child: Text(ht('hMediaFormatsTitle')),
                              ),
                            if (player.lastGoodVariant != null &&
                                player.lastGoodVariant != player.variantId)
                              TextButton(
                                style: TextButton.styleFrom(
                                  backgroundColor: Colors.white.withValues(
                                    alpha: 0.1,
                                  ),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: widget.active
                                    ? () => _perform(
                                        () => player.switchVersion(
                                          player.lastGoodVariant!,
                                        ),
                                      )
                                    : null,
                                child: Text(
                                  ht('hRestorePreviousWorkingVersion248'),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (identical(widget.flow?.menu?._owner, this)) {
      widget.flow?.menu?._owner = null;
    }
    _bindTabs(null);
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _restoreSpeed();
    _resetWindow();
    _feedbackTimer?.cancel();
    _togglePulseTimer?.cancel();
    _hide?.cancel();
    player.removeListener(_changed);
    super.dispose();
  }
}

class _TimelineSegmentsPainter extends CustomPainter {
  const _TimelineSegmentsPainter({
    required this.segments,
    required this.durationMs,
    required this.trackHeight,
  });

  final List<CommunitySegmentMarker> segments;
  final double durationMs;
  final double trackHeight;

  @override
  void paint(Canvas canvas, Size size) {
    if (durationMs <= 0 || size.width <= 0) return;
    final cy = size.height / 2;
    for (final segment in segments) {
      final startMs = segment.start.inMilliseconds.toDouble();
      final endMs = segment.end.inMilliseconds.toDouble();
      final startRatio = (startMs / durationMs).clamp(0.0, 1.0);
      final startX = startRatio * size.width;
      if (segment.skip && endMs > startMs) {
        final endRatio = (endMs / durationMs).clamp(0.0, 1.0);
        final endX = math.max(startX + 4, endRatio * size.width);
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTRB(
            startX,
            cy - trackHeight / 2 - 0.5,
            endX.clamp(0.0, size.width),
            cy + trackHeight / 2 + 0.5,
          ),
          const Radius.circular(2),
        );
        canvas.drawRRect(
          rect,
          Paint()..color = const Color(0xFFFFB74D).withValues(alpha: 0.9),
        );
      } else {
        canvas.drawCircle(
          Offset(startX, cy),
          trackHeight * 0.95,
          Paint()..color = const Color(0xFF4DD0E1),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TimelineSegmentsPainter old) =>
      old.durationMs != durationMs ||
      old.trackHeight != trackHeight ||
      old.segments != segments;
}

/// Keep the cover clear when transport or a seek returns almost immediately.

/// The crossed mark stays legible on bright video and without colour.
class _DanmakuIcon extends StatelessWidget {
  const _DanmakuIcon({
    this.enabled = true,
    this.settings = false,
    required this.inTabs,
  });
  final bool inTabs;

  final bool enabled;
  final bool settings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = inTabs
        ? (enabled && !settings ? scheme.primary : scheme.onSurfaceVariant)
        : IconTheme.of(context).color ?? Colors.white;
    final chinese = HostStrings.locale.languageCode == 'zh';
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 26,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 24,
              height: 21,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: inTabs ? null : Colors.black26,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: color, width: 1.7),
              ),
              child: Text(
                chinese ? '弹' : 'DM',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: color,
                  fontSize: chinese ? 14 : 10,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
            ),
            if (!enabled)
              Transform.rotate(
                angle: .72,
                child: Container(
                  width: 26,
                  height: 4,
                  color: inTabs ? scheme.surface : Colors.black87,
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: ColoredBox(color: color),
                ),
              ),
            if (settings)
              Positioned(
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: inTabs ? scheme.surface : const Color(0xFF191919),
                  ),
                  child: Icon(Icons.settings_rounded, size: 13, color: color),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
