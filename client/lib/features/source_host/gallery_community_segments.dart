import 'dart:async';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../core/network/system_proxy.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/video_playback.dart';
import 'video_player_controls.dart';
import '../../shared/widgets/wow_toast.dart';

typedef CommunitySegmentMarker = ({Duration start, Duration end, bool skip});
typedef _Segment = CommunitySegmentMarker;

/// Displays suggested seeks for the current asset on the existing player clock.
class GalleryCommunitySegments extends StatefulWidget {
  const GalleryCommunitySegments({
    required this.registry,
    required this.asset,
    required this.operation,
    required this.player,
    required this.showList,
    required this.interactive,
    required this.onMenuChanged,
    this.onSegmentsLoaded,
    this.mode = 'prompt',
    super.key,
  });

  final SourceRegistry registry;
  final AssetRef asset;
  final String operation;
  final VideoPlaybackController player;
  final bool showList, interactive;
  final ValueChanged<bool> onMenuChanged;
  final ValueChanged<List<CommunitySegmentMarker>>? onSegmentsLoaded;
  final String mode;

  @override
  State<GalleryCommunitySegments> createState() =>
      _GalleryCommunitySegmentsState();
}

class _GalleryCommunitySegmentsState extends State<GalleryCommunitySegments> {
  final _read = PluginCancellation();
  late final String _session, _proxy;
  List<_Segment>? _segments;
  bool _failed = false, _menuOpen = false;
  final _autoSkipped = <_Segment>{};
  Duration? _undoPosition;
  Timer? _undoTimer;
  String get _instance => widget.asset.work.instanceId;
  bool get _current =>
      mounted &&
      !_read.isCancelled &&
      widget.registry.browseSessionContext(_instance) == _session &&
      SystemProxyManager.instance.contextKey == _proxy;

  @override
  void initState() {
    super.initState();
    _session = widget.registry.browseSessionContext(_instance);
    _proxy = SystemProxyManager.instance.contextKey;
    if (widget.mode != 'off') {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final result = await widget.registry.call(_instance, widget.operation, {
        'workId': widget.asset.work.id,
        'assetId': widget.asset.id,
      }, cancellation: _read);
      if (!_current) return;
      final rows = result['segments'];
      if (result['assetId'] != widget.asset.id ||
          rows is! List ||
          rows.length > 200) {
        throw const FormatException('Invalid community segment timeline');
      }
      final segments = <_Segment>{};
      for (final row in jsonMaps(rows)) {
        final start = row['startMs'], end = row['endMs'], kind = row['kind'];
        if (start is! int ||
            end is! int ||
            start < 0 ||
            end > 86400000 ||
            !(kind == 'skip' && end > start ||
                kind == 'point' && start == end)) {
          continue;
        }
        segments.add((
          start: Duration(milliseconds: start),
          end: Duration(milliseconds: end),
          skip: kind == 'skip',
        ));
      }
      final sorted = segments.toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      setState(() => _segments = sorted);
      widget.onSegmentsLoaded?.call(sorted);
    } catch (_) {
      if (_current) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    _read.cancel();
    super.dispose();
  }

  bool _fits(_Segment segment, Duration duration) =>
      segment.start < duration && segment.end <= duration;

  Future<void> _seek(
    _Segment segment,
    Duration position, {
    bool recordUndo = false,
  }) async {
    final player = widget.player;
    if (!_current ||
        !widget.interactive ||
        !player.seekable ||
        player.seeking ||
        ModalRoute.of(context)?.isCurrent == false ||
        !_fits(segment, player.value?.duration ?? Duration.zero)) {
      return;
    }
    final previous = player.value?.position;
    try {
      await player.seek(position);
      if (recordUndo && previous != null && mounted && _current) {
        _undoTimer?.cancel();
        setState(() => _undoPosition = previous);
        _undoTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _undoPosition = null);
        });
      }
    } catch (_) {
      if (mounted && _current) {
        showWowToast(
          context,
          ht('hCommunitySeekFailed'),
          tone: WowToastTone.error,
        );
      }
    }
  }

  Future<void> _undoSkip() async {
    final target = _undoPosition;
    if (target == null || !_current || !widget.interactive) return;
    _undoTimer?.cancel();
    setState(() => _undoPosition = null);
    try {
      await widget.player.seek(target);
    } catch (_) {}
  }

  String _timeLabel(_Segment segment) => segment.skip
      ? '${videoTime(segment.start)}–${videoTime(segment.end)}'
      : videoTime(segment.start);

  void _menuChanged(bool open) {
    setState(() => _menuOpen = open);
    widget.onMenuChanged(open);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.player,
    builder: (context, _) {
      final player = widget.player;
      final value = player.value;
      if (!_current ||
          widget.mode == 'off' ||
          !widget.interactive ||
          !player.seekable ||
          value == null) {
        return const SizedBox.shrink();
      }
      final segments = _segments
          ?.where((s) => _fits(s, value.duration))
          .toList();
      if (segments == null || segments.isEmpty) {
        return widget.showList
            ? Chip(
                label: Text(
                  ht(
                    _failed
                        ? 'hCommunityUnavailable'
                        : segments == null
                        ? 'hCommunityLoading'
                        : 'hCommunityEmpty',
                  ),
                ),
              )
            : const SizedBox.shrink();
      }
      final active = player.seeking
          ? null
          : segments
                .where(
                  (s) =>
                      s.skip &&
                      s.start <= value.position &&
                      value.position < s.end,
                )
                .firstOrNull;
      if (active != null && !_menuOpen) {
        if (widget.mode == 'autoSkip' && !_autoSkipped.contains(active)) {
          _autoSkipped.add(active);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _current) {
              unawaited(_seek(active, active.end, recordUndo: true));
            }
          });
          return const SizedBox.shrink();
        }
        return FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: 0.72),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: const StadiumBorder(),
          ),
          onPressed: () =>
              unawaited(_seek(active, active.end, recordUndo: true)),
          icon: const Icon(Icons.skip_next_rounded, size: 18),
          label: Text('${ht('hCommunitySkip')} · ${_timeLabel(active)}'),
        );
      }
      final undoButton = _undoPosition != null && !_menuOpen
          ? FilledButton.tonalIcon(
              key: const ValueKey('community-skip-undo'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: 0.72),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                shape: const StadiumBorder(),
              ),
              onPressed: () => unawaited(_undoSkip()),
              icon: const Icon(Icons.undo_rounded, size: 16),
              label: Text(hostLabel('已跳过 · 撤销')),
            )
          : null;
      if (!widget.showList) {
        return undoButton ?? const SizedBox.shrink();
      }
      final listButton = PopupMenuButton<_Segment>(
        tooltip: ht('hCommunitySegments'),
        enabled: !player.seeking,
        onOpened: () => _menuChanged(true),
        onCanceled: () => _menuChanged(false),
        onSelected: (segment) {
          _menuChanged(false);
          unawaited(_seek(segment, segment.start));
        },
        itemBuilder: (_) => [
          for (final segment in segments)
            PopupMenuItem(
              value: segment,
              child: Text(
                '${ht(segment.skip ? 'hCommunityRange' : 'hCommunityHighlight')} · ${_timeLabel(segment)}',
              ),
            ),
        ],
        child: Chip(
          avatar: const Icon(Icons.bookmarks_outlined, size: 18),
          label: Text(ht('hCommunitySegments')),
        ),
      );
      return Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [if (undoButton != null) undoButton, listButton],
      );
    },
  );
}
