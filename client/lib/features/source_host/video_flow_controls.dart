part of 'video_player_controls.dart';

/// Supplied only by the vertical browser. Fullscreen keeps the regular controls.
class VideoFlowChrome {
  const VideoFlowChrome({
    required this.portrait,
    required this.changeMode,
    required this.loading,
    this.timer,
    this.regular = false,
    this.canFilter = true,
    this.fromDetail = false,
    this.originAsset,
    this.resolveRatio,
    this.menu,
    this.coverKey,
    this.previous,
    this.next,
  });
  final bool portrait, loading, regular, canFilter, fromDetail;
  final String? originAsset;
  final ValueChanged<double>? resolveRatio;
  final VideoFlowMenu? menu;
  final GlobalKey? coverKey;
  final VoidCallback changeMode;

  final FlowSleep? timer;
  final VoidCallback? previous, next;
}

/// Keep the toolbar stationary while the visible media changes underneath it.
class VideoFlowMenu {
  _VideoPlayerControlsState? _owner;

  Widget button(
    BuildContext context, {
    required bool portrait,
    required bool canFilter,
  }) {
    final label = ht('hPlaybackOptions79');
    final mode = ht(portrait ? 'hFlowPortrait' : 'hFlowAll');
    return IconButton(
      key: const ValueKey('video-options-button'),
      tooltip: canFilter ? '$label · $mode' : label,
      color: Colors.white,
      style: IconButton.styleFrom(minimumSize: const Size.square(48)),
      onPressed: () {
        final owner = _owner;
        if (owner != null && owner.mounted && owner.widget.active) {
          unawaited(owner._showOptions(label, owner._menuEntries()));
        }
      },
      icon: const Icon(Icons.more_vert),
    );
  }
}

/// Avoid a flash of progress during a warm handoff.
class VideoFlowProgress extends StatefulWidget {
  const VideoFlowProgress({super.key});
  @override
  State<VideoFlowProgress> createState() => _VideoFlowProgressState();
}

class _VideoFlowProgressState extends State<VideoFlowProgress> {
  Timer? _delay;
  @override
  void initState() {
    super.initState();
    _delay = Timer(
      const Duration(milliseconds: 200),
      () => setState(() => _delay = null),
    );
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _delay == null
      ? const IgnorePointer(
          child: Center(
            child: CircularProgressIndicator(
              color: Colors.white,
              strokeWidth: 2,
            ),
          ),
        )
      : const SizedBox.shrink();
}

/// A video page may detach before the PageView reports the settled index.
/// This slot belongs to one browser route and never stores playback rights.
class FlowSleep {
  SleepCountdown? pending;
}

extension _VideoFlowControls on _VideoPlayerControlsState {
  bool get _isVertical {
    if (player.videoSizeReady && player.value != null) {
      return player.value!.aspectRatio < 1;
    }
    final width = widget.media.width, height = widget.media.height;
    return width != null && height != null && width > 0 && height > 0
        ? width < height
        : widget.flow!.portrait;
  }

  Widget _detailsButton({bool label = false}) {
    final flow = widget.flow!;
    final hint = ht(
      flow.fromDetail && flow.originAsset == widget.media.id
          ? 'hFlowReturnDetail'
          : 'hFlowDetails',
    );
    return IconButton(
      key: const ValueKey('video-player-details'),
      tooltip: hint,
      onPressed: widget.onDetails,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(48),
        padding: const EdgeInsets.all(4),
      ),
      icon: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.article_outlined),
          if (label)
            Text(
              ht('hPostDetails'),
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget _flowOverlay(Size? size) => LayoutBuilder(
    builder: (context, bounds) {
      final viewport = Offset.zero & bounds.biggest;
      final fitted = size == null || size.isEmpty
          ? viewport
          : Alignment.center.inscribe(
              applyBoxFit(
                _crop ? BoxFit.cover : BoxFit.contain,
                size,
                viewport.size,
              ).destination,
              viewport,
            );
      final padding = MediaQuery.paddingOf(context);
      final area = fitted
          .intersect(viewport)
          .intersect(
            Rect.fromLTRB(
              padding.left,
              padding.top + 56,
              viewport.right - padding.right,
              viewport.bottom - padding.bottom - 154,
            ),
          );
      if (area.width <= 16 || area.height <= 0) return const SizedBox.shrink();
      return Stack(
        children: [
          Positioned.fromRect(
            rect: const EdgeInsets.symmetric(horizontal: 8).deflateRect(area),
            child: IgnorePointer(
              child: ClipRect(
                key: const ValueKey('video-flow-overlay'),
                child: widget.overlay!,
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _flowControls(VideoFlowChrome flow) {
    final value = player.value;
    final engine = player.engine;
    final ready = player.videoSizeReady && value != null && engine != null;
    final playing = value?.isPlaying == true;
    final title = widget.title;
    final controls = ThemeData.dark().copyWith(
      colorScheme: Theme.of(
        context,
      ).colorScheme.copyWith(onSurface: Colors.white),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size.square(48),
        ),
      ),
    );
    return Theme(
      data: controls,
      child: Material(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              label: playing ? ht('hPause618') : ht('hPlay75'),
              button: true,
              onTap: _toggle,
              customSemanticsActions: {
                if (flow.previous != null)
                  CustomSemanticsAction(label: ht('hFlowPrev')): flow.previous!,
                if (flow.next != null)
                  CustomSemanticsAction(label: ht('hFlowNext')): flow.next!,
              },
              child: GestureDetector(
                key: const ValueKey('video-flow-surface'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: widget.active ? _toggle : null,
                onDoubleTap: widget.active ? widget.onLike : null,
                onLongPressStart: _holdSpeed,
                onLongPressCancel: _restoreSpeed,
                onLongPressEnd: (_) => _restoreSpeed(),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (ready && widget.showVideoOutput)
                      ClipRect(
                        child: FittedBox(
                          fit: _crop ? BoxFit.cover : BoxFit.contain,
                          child: SizedBox(
                            key: widget.videoKey,
                            width: value.size.width,
                            height: value.size.height,
                            child: engine.view,
                          ),
                        ),
                      ),
                    if (widget.poster != null)
                      IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: player.firstFrameReady ? 0 : 1,
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 120),
                          onEnd:
                              player.firstFrameReady &&
                                  engine is NativeVideoEngine
                              ? engine.markCoverFadeCompleted
                              : null,
                          child: Center(child: widget.poster),
                        ),
                      ),
                    if (widget.overlay != null)
                      _flowOverlay(ready ? value.size : null),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black54,
                            Colors.transparent,
                            Colors.transparent,
                            Colors.black87,
                          ],
                          stops: [0, .17, .61, 1],
                        ),
                      ),
                    ),
                    if (!playing &&
                        player.firstFrameReady &&
                        _activeHoldSpeed == null &&
                        player.error == null)
                      Center(
                        child: Icon(
                          player.completed
                              ? Icons.replay_rounded
                              : Icons.play_arrow_rounded,
                          size: 64,
                          color: Colors.white70,
                        ),
                      ),
                    if (_activeHoldSpeed != null && player.error == null)
                      Center(
                        child: Text(
                          '$_activeHoldSpeed×',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                          ),
                        ),
                      ),
                    if (player.error != null)
                      Center(
                        child: FilledButton(
                          onPressed: _toggle,
                          child: Text(ht('hRetry659')),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final short =
                      bounds.maxHeight < 440 ||
                      MediaQuery.textScalerOf(context).scale(14) > 22;
                  return Stack(
                    children: [
                      if (flow.menu == null)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: Row(
                            children: [
                              const BackButton(color: Colors.white),
                              const Spacer(),
                              _options(),
                            ],
                          ),
                        ),
                      Positioned(
                        right: 4,
                        top: 52,
                        bottom: 52,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black38,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.onComments != null)
                                    IconButton(
                                      tooltip: ht('hFlowComments'),
                                      onPressed: widget.onComments,
                                      icon: const Icon(
                                        Icons.mode_comment_outlined,
                                      ),
                                    ),
                                  if (widget.flowActions != null)
                                    widget.flowActions!,
                                  if (widget.onDanmaku != null)
                                    _danmakuButton(),
                                  if (widget.media.hasAudio != false)
                                    IconButton(
                                      tooltip: player.muted
                                          ? ht('hUnmute294')
                                          : ht('hMute288'),
                                      onPressed: () => _perform(() async {
                                        final next = !player.muted;
                                        await player.setMuted(next);
                                        if (mounted) {
                                          widget.onMutedChanged?.call(next);
                                        }
                                      }),
                                      icon: Icon(
                                        player.muted
                                            ? Icons.volume_off_outlined
                                            : Icons.volume_up_outlined,
                                      ),
                                    ),
                                  if (_isVertical)
                                    _detailsButton(label: true)
                                  else
                                    IconButton(
                                      tooltip: ht('hPlayFullscreen407'),
                                      onPressed: ready
                                          ? widget.onFullscreen
                                          : null,
                                      icon: const Icon(
                                        Icons.fullscreen_rounded,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 16,
                        right: 64,
                        bottom: 54,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_dragging)
                              Text(
                                '${videoTime(Duration(milliseconds: _position?.round() ?? 0))} / ${videoTime(value?.duration ?? Duration.zero)}',
                                style: const TextStyle(color: Colors.white),
                                maxLines: 1,
                              )
                            else ...[
                              if (!short && widget.creator?.isNotEmpty == true)
                                InkWell(
                                  onTap: widget.onCreator,
                                  child: Container(
                                    alignment: Alignment.centerLeft,
                                    height: 48,
                                    child: Row(
                                      children: [
                                        if (widget.avatar != null) ...[
                                          widget.avatar!,
                                          const SizedBox(width: 8),
                                        ],
                                        Expanded(
                                          child: Text(
                                            '@${widget.creator}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 17,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (title.isNotEmpty)
                                InkWell(
                                  onTap: widget.onDetails,
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                    ),
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      title,
                                      maxLines: short ? 1 : 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                      Positioned(
                        left: 4,
                        right: 4,
                        bottom: 0,
                        height: 48,
                        child: _timeline(),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
