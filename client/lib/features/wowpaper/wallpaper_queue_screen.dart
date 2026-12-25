import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import '../source_host/gallery_preview_origin.dart';
import 'wallpaper_clip_editor_screen.dart';
import 'wallpaper_local_media.dart';
import 'wallpaper_pending_deck.dart';
import 'wallpaper_queue_state.dart';
import 'wallpaper_timeline.dart';

class WallpaperQueueScreen extends StatefulWidget {
  const WallpaperQueueScreen({
    super.key,
    this.selection = const [],
    this.handoff,
    this.capsuleOrigin,
  });

  final List<WallpaperLocalMedia> selection;
  final GalleryMediaHandoff? handoff;
  final Rect? capsuleOrigin;

  /// Opens the local queue with a pending candidate selection. Media is imported
  /// only when the user adds it to the timeline, and can be added multiple times.
  static Future<void> open(
    BuildContext context,
    List<WallpaperLocalMedia> selection, {
    GalleryPreviewOrigin? origin,
    Rect? capsuleOrigin,
  }) => GalleryMediaHandoff.open(
    context,
    rootNavigator: true,
    origin: origin,
    builder: (handoff) => WallpaperQueueScreen(
      selection: selection,
      handoff: handoff,
      capsuleOrigin: capsuleOrigin,
    ),
  );

  @override
  State<WallpaperQueueScreen> createState() => _WallpaperQueueScreenState();
}

class _WallpaperQueueScreenState extends State<WallpaperQueueScreen>
    with WidgetsBindingObserver {
  final _draft = _newDraftId();
  Map<String, dynamic>? _state;
  bool _busy = false;
  bool _askingToLeave = false;
  bool _candidatesCollapsed = false;
  final _addedCounts = <int, int>{};
  int? _importing;
  String? _landedClip;
  int _mediaEpoch = 0;
  List<Map<String, dynamic>>? _editingEntries;

  List<Map<String, dynamic>> _rows(String key) =>
      wallpaperQueueRows(_state, key);
  bool get _dirty => _state?['draftDirty'] == true;
  bool get _timelineLive => _state?['timelineLive'] == true;

  static String _newDraftId() {
    final random = Random.secure();
    return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _run('queueState');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _mediaEpoch++;
    } else if (state == AppLifecycleState.resumed) {
      _run('queueState');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_discard());
    super.dispose();
  }

  Future<void> _discard() async {
    try {
      await wallpaperChannel.invokeMethod<String>('queueDiscard', {
        'draft': _draft,
      });
    } on PlatformException {
      // Native also releases remaining drafts with the activity.
    } on MissingPluginException {
      // The app is detaching.
    }
  }

  Future<bool> _run(
    String method, [
    Map<String, Object?>? args,
    bool showOutcomeToast = false,
  ]) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _editingEntries = _optimisticEntries(method, args);
    });
    try {
      final includeDraft = method != 'queueApply';
      final next = await wallpaperChannel.invokeMethod<String>(method, {
        ...?args,
        if (includeDraft) 'draft': _draft,
      });
      if (next == null &&
          (method == 'queuePick' || method == 'queueApplyTimeline')) {
        return true;
      }
      if (next == null) throw const FormatException('Missing queue state');
      final decoded = jsonDecode(next) as Map<String, dynamic>;
      if (!mounted) return false;
      setState(() {
        _state = decoded;
        _editingEntries = null;
      });
      if (method == 'queueApply' && showOutcomeToast) {
        final history = _rows('history');
        if (history.isNotEmpty) {
          final code = history.first['code'] as String?;
          final ok = code == 'applied';
          showWowToast(
            context,
            ht(wallpaperOutcomeLabels[code] ?? 'hWallpaperFailed'),
            tone: ok ? WowToastTone.success : WowToastTone.error,
          );
        }
      }
      if (method == 'queueApplyTimeline') {
        final outcome = decoded['applyOutcome'] as String?;
        if (outcome == 'hot_reloaded') {
          showWowToast(
            context,
            ht('hWallpaperQueueTimelineUpdated'),
            tone: WowToastTone.success,
          );
        } else if (outcome == 'confirmed') {
          showWowToast(
            context,
            ht('hWallpaperApplied'),
            tone: WowToastTone.success,
          );
        } else if (outcome != null && outcome != 'cancelled') {
          showWowToast(
            context,
            ht('hWallpaperUnknown'),
            tone: WowToastTone.warning,
          );
        }
      }
      return true;
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hWallpaperQueueUnavailable'),
          tone: WowToastTone.error,
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _editingEntries = null;
        });
      }
    }
  }

  // Keep committed local edits visible without jitter while Android persists.
  List<Map<String, dynamic>>? _optimisticEntries(
    String method,
    Map<String, Object?>? args,
  ) {
    final rows = [
      for (final row in _rows('entries')) Map<String, dynamic>.from(row),
    ];
    if (method == 'queueTrim') {
      final id = args?['id'];
      final from = rows.indexWhere((row) => row['id'] == id);
      if (from < 0) return null;
      rows[from] = {
        ...rows[from],
        'startMs': args?['startMs'],
        'endMs': args?['endMs'],
      };
      return rows;
    }
    if (method == 'queueUpdateClip') {
      final id = args?['id'];
      final from = rows.indexWhere((row) => row['id'] == id);
      if (from < 0) return null;
      rows[from] = {
        ...rows[from],
        for (final entry in (args ?? const {}).entries)
          if (entry.key != 'draft' && entry.value != null)
            entry.key: entry.value,
      };
      return rows;
    }
    if (method == 'queueRemoveMany') {
      final ids = (args?['ids'] as List?)?.toSet() ?? const {};
      rows.removeWhere((row) => ids.contains(row['id']));
      return rows;
    }
    if (method == 'queueClear') {
      return const [];
    }
    if (method == 'queueMoveMany') {
      final selected = (args?['ids'] as List?)?.toSet() ?? const {};
      final direction = args?['direction'] as int? ?? 0;
      if (direction == -1) {
        for (var i = 1; i < rows.length; i++) {
          if (selected.contains(rows[i]['id']) &&
              !selected.contains(rows[i - 1]['id'])) {
            final moved = rows.removeAt(i);
            rows.insert(i - 1, moved);
          }
        }
        return rows;
      } else if (direction == 1) {
        for (var i = rows.length - 2; i >= 0; i--) {
          if (selected.contains(rows[i]['id']) &&
              !selected.contains(rows[i + 1]['id'])) {
            final moved = rows.removeAt(i);
            rows.insert(i + 1, moved);
          }
        }
        return rows;
      }
    }
    return null;
  }

  Future<void> _addSelection(List<int> indices, {bool dropped = false}) async {
    if (_busy || indices.isEmpty) return;
    final existing = _rows('entries').map((item) => item['id']).toSet();
    final epoch = _mediaEpoch;
    final route = ModalRoute.of(context);
    bool current() =>
        mounted && _mediaEpoch == epoch && route?.isCurrent == true;
    setState(() {
      _busy = true;
      _importing = dropped && indices.length == 1 ? indices.single : null;
    });
    final addedIndices = <int>[];
    var failedCount = 0;
    try {
      for (final index in indices) {
        final media = widget.selection[index];
        if (!current()) break;
        String? token;
        try {
          final auth = media.registry.captureCompletedAuthentication(
            media.work.instanceId,
          );
          final input = await media.resolve();
          if (input == null || !current()) {
            failedCount++;
            continue;
          }
          auth.checkCurrent();
          token = await wallpaperChannel.invokeMethod<String>('prepare', {
            'kind': input.kind,
            'uri': input.uri,
            'root': input.root,
            'video': media.video,
          });
          if (token == null || !current() || await media.resolve() != input) {
            failedCount++;
            continue;
          }
          if (!current()) continue;
          auth.checkCurrent();
          final outcome = await wallpaperChannel.invokeMethod<String>(
            'queueAdd',
            {'token': token, 'title': media.work.title, 'draft': _draft},
          );
          if (outcome == 'added') {
            addedIndices.add(index);
          } else {
            failedCount++;
          }
        } catch (_) {
          failedCount++;
        } finally {
          if (token != null) {
            try {
              await wallpaperChannel.invokeMethod<void>('release', {
                'token': token,
              });
            } on PlatformException {
              // The staging store reclaims orphan files.
            } on MissingPluginException {
              // The app is detaching.
            }
          }
        }
      }
    } finally {
      if (mounted) {
        try {
          final raw = await wallpaperChannel.invokeMethod<String>(
            'queueState',
            {'draft': _draft},
          );
          final next = jsonDecode(raw!) as Map<String, dynamic>;
          if (mounted) {
            setState(() {
              _state = next;
              for (final idx in addedIndices) {
                _addedCounts[idx] = (_addedCounts[idx] ?? 0) + 1;
              }
              if (addedIndices.isNotEmpty) {
                _landedClip =
                    (_rows('entries').lastWhere(
                          (item) => !existing.contains(item['id']),
                          orElse: () => const {},
                        )['id'])
                        as String?;
              }
            });
            if (mounted &&
                current() &&
                addedIndices.isEmpty &&
                failedCount > 0) {
              showWowToast(
                context,
                ht('hWallpaperUnavailable'),
                tone: WowToastTone.error,
              );
            }
          }
        } catch (_) {
          if (mounted && current()) {
            showWowToast(
              context,
              ht('hWallpaperQueueUnavailable'),
              tone: WowToastTone.error,
            );
          }
        } finally {
          if (mounted) {
            setState(() {
              _importing = null;
              _busy = false;
            });
          }
        }
      }
    }
  }

  Future<void> _duplicateClips(List<String> ids) async {
    if (_busy || ids.isEmpty) return;
    for (final id in ids) {
      if (!mounted) return;
      final ok = await _run('queueDuplicate', {'id': id});
      if (!ok) break;
    }
  }

  Future<void> _openClipEditor(WallpaperClip clip) async {
    if (_busy) return;
    final edited = await WallpaperClipEditorScreen.open(
      context,
      clip: clip,
      onReplaceMedia: (bytes) async {
        final raw = await wallpaperChannel
            .invokeMethod<String>('queueReplaceClipMedia', {
              'id': clip.id,
              'bytes': bytes,
              'ext': 'png',
              'draft': _draft,
              'resetFraming': true,
            });
        if (raw == null) return null;
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        if (mounted) {
          setState(() => _state = decoded);
        }
        final updatedRow = wallpaperQueueRows(
          decoded,
          'entries',
        ).where((row) => row['id'] == clip.id).firstOrNull;
        return updatedRow == null ? null : WallpaperClip.fromJson(updatedRow);
      },
    );
    if (edited == null || !mounted) return;
    await _run('queueUpdateClip', edited.toUpdateArgs());
  }

  Future<void> _applyQueue(List<WallpaperClip> clips) async {
    if (_busy || clips.isEmpty) return;
    if (clips.length == 1 && !clips.first.video) {
      final clip = clips.first;
      final mode = await showWowActionSheet<String>(
        context: context,
        builder: (sheet) => WowActionSheet(
          title: ht('hWallpaperSet'),
          sections: [
            WowActionSection(
              children: [
                ListTile(
                  leading: const Icon(Icons.wallpaper_rounded),
                  title: Text(ht('hWallpaperQueueApplyStaticBoth')),
                  onTap: () => Navigator.of(sheet).pop('static_both'),
                ),
                ListTile(
                  leading: const Icon(Icons.home_outlined),
                  title: Text(ht('hWallpaperQueueApplyStaticHome')),
                  onTap: () => Navigator.of(sheet).pop('static_home'),
                ),
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: Text(ht('hWallpaperQueueApplyStaticLock')),
                  onTap: () => Navigator.of(sheet).pop('static_lock'),
                ),
                ListTile(
                  leading: const Icon(Icons.play_circle_outline_rounded),
                  title: Text(ht('hWallpaperQueueApplyLive')),
                  onTap: () => Navigator.of(sheet).pop('live'),
                ),
              ],
            ),
          ],
        ),
      );
      if (mode == null || !mounted) return;
      if (mode == 'live') {
        await _run('queueApplyTimeline');
        return;
      }
      final which = switch (mode) {
        'static_home' => 1,
        'static_lock' => 2,
        _ => 3,
      };
      if (_dirty && !await _run('queueCommit')) return;
      await _run('queueApply', {'id': clip.id, 'which': which}, true);
      return;
    }

    // Multi-clip or video queue -> apply as unified live timeline wallpaper.
    await _run('queueApplyTimeline');
  }

  Future<void> _clearQueue() async {
    if (_busy) return;
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: ht('hWallpaperQueueClear'),
      message: ht('hWallpaperQueueClearConfirm'),
      confirmLabel: MaterialLocalizations.of(context).okButtonLabel,
      cancelLabel: MaterialLocalizations.of(context).cancelButtonLabel,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run('queueClear');
  }

  Widget _dropTrack(Widget track, List<int> allIndices) {
    return DragTarget<int>(
      key: const ValueKey('wallpaper-pending-drop'),
      onWillAcceptWithDetails: (details) =>
          !_busy && allIndices.contains(details.data),
      onAcceptWithDetails: (details) =>
          _addSelection([details.data], dropped: true),
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty || _importing != null;
        final colors = Theme.of(context).colorScheme;
        return AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : WowDesignTokens.fastMotion,
          decoration: BoxDecoration(
            color: active
                ? colors.secondaryContainer.withValues(alpha: 0.45)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
            border: active
                ? Border.all(color: colors.primary, width: 1.5)
                : null,
          ),
          child: track,
        );
      },
    );
  }

  Future<void> _leave() async {
    if (_busy || _askingToLeave || !_dirty) return;
    _askingToLeave = true;
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
          ),
          title: Text(ht('hWallpaperQueueSaveChanges')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: Text(ht('hCancel393')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(ht('hWallpaperQueueDiscardChanges')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(ht('hSave44')),
            ),
          ],
        ),
      );
      if (!mounted || save == null) return;
      if (save && !await _run('queueCommit')) return;
      if (mounted) Navigator.of(context).pop();
    } finally {
      _askingToLeave = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    final state = _state;
    final items = _editingEntries ?? _rows('entries');
    final clips = items.map(WallpaperClip.fromJson).toList(growable: false);
    final candidateIndices = List<int>.generate(
      widget.selection.length,
      (i) => i,
      growable: false,
    );

    return PopScope(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(ht('hWallpaperQueue')),
              if (_timelineLive && clips.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.success.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: tokens.success.withValues(alpha: 0.45),
                      width: 0.7,
                    ),
                  ),
                  child: Text(
                    ht('hWallpaperQueueLiveRunning'),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: tokens.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            IconButton(
              tooltip: ht('hWallpaperQueuePick'),
              onPressed: _busy ? null : () => _run('queuePick'),
              icon: const Icon(Icons.add_photo_alternate_outlined),
            ),
            if (clips.isNotEmpty)
              PopupMenuButton<String>(
                enabled: !_busy,
                onSelected: (value) {
                  if (value == 'clear') unawaited(_clearQueue());
                },
                itemBuilder: (_) => [
                  PopupMenuItem<String>(
                    value: 'clear',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_sweep_outlined,
                          size: 18,
                          color: tokens.danger,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          ht('hWallpaperQueueClear'),
                          style: TextStyle(color: tokens.danger),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            if (clips.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 12, start: 4),
                child: FilledButton(
                  key: const ValueKey('wallpaper-queue-apply'),
                  onPressed: _busy ? null : () => _applyQueue(clips),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: Text(ht('hWallpaperQueueApplyAll')),
                ),
              ),
          ],
        ),
        body: ListView(
          padding: wowScrollPadding(
            context,
            const EdgeInsets.only(bottom: WowDesignTokens.space24),
          ),
          children: [
            // Candidate Wallpapers Dock mounts on Frame 0 at the top so
            // shared-element handoff from Phone Gallery Detail lands directly
            // and smoothly without an intermediate spinner or scroll.
            if (candidateIndices.isNotEmpty) ...[
              const SizedBox(height: WowDesignTokens.space8),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: WowDesignTokens.space16,
                ),
                child: Row(
                  children: [
                    Text(
                      '${ht('hWallpaperQueueCandidates')} (${candidateIndices.length})',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: tokens.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    if (candidateIndices.length > 1)
                      TextButton.icon(
                        onPressed: _busy || state == null
                            ? null
                            : () => _addSelection(candidateIndices),
                        icon: const Icon(Icons.playlist_add, size: 18),
                        label: Text(
                          ht('hWallpaperQueueAddSelection', [
                            candidateIndices.length,
                          ]),
                        ),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(
                        () => _candidatesCollapsed = !_candidatesCollapsed,
                      ),
                      icon: Icon(
                        _candidatesCollapsed
                            ? Icons.expand_more_rounded
                            : Icons.expand_less_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                key: const ValueKey('wallpaper-pending-deck'),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : WowDesignTokens.standardMotion,
                alignment: Alignment.topCenter,
                curve: WowDesignTokens.standardEasing,
                child: _candidatesCollapsed
                    ? const SizedBox.shrink()
                    : WallpaperPendingDeck(
                        selection: widget.selection,
                        pending: candidateIndices,
                        enabled: !_busy && state != null,
                        importing: _importing,
                        handoff: widget.handoff,
                        capsuleOrigin: widget.capsuleOrigin,
                        addedCounts: _addedCounts,
                        compact: false,
                        onAdd: (index) =>
                            _addSelection([index], dropped: true),
                      ),
              ),
              const SizedBox(height: WowDesignTokens.space8),
            ],
            if (state == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: _busy
                    ? const Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : Center(child: Text(ht('hWallpaperQueueUnavailable'))),
              ),
            if (state != null) ...[
              if (items.isEmpty)
                _dropTrack(
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WowDesignTokens.space24,
                      vertical: 48,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: tokens.subtle,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.wallpaper_outlined,
                            size: 28,
                            color: tokens.muted,
                          ),
                        ),
                        const SizedBox(height: WowDesignTokens.space12),
                        Text(
                          ht('hWallpaperQueueEmpty'),
                          textAlign: TextAlign.center,
                          style: Theme.of(
                            context,
                          ).textTheme.bodyMedium?.copyWith(color: tokens.muted),
                        ),
                        const SizedBox(height: WowDesignTokens.space16),
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : () => _run('queuePick'),
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: Text(ht('hWallpaperQueuePick')),
                        ),
                      ],
                    ),
                  ),
                  candidateIndices,
                )
              else
                WallpaperTimeline(
                  key: const ValueKey('wallpaper-timeline'),
                  clips: clips,
                  enabled: !_busy,
                  landedClip: _landedClip,
                  wrapTrack: (track) => _dropTrack(track, candidateIndices),
                  onTrim: (id, start, end) => _run('queueTrim', {
                    'id': id,
                    'startMs': start,
                    'endMs': end,
                  }),
                  onUpdateFraming:
                      (
                        id, {
                        required scale,
                        required offsetX,
                        required offsetY,
                      }) => _run('queueUpdateClip', {
                        'id': id,
                        'scale': scale,
                        'offsetX': offsetX,
                        'offsetY': offsetY,
                      }),
                  onMoveSelected: (ids, direction) => _run('queueMoveMany', {
                    'ids': ids,
                    'direction': direction,
                  }),
                  onDuplicateClips: _duplicateClips,
                  onRemoveSelected: (ids) => _run(
                    ids.length == 1 ? 'queueRemove' : 'queueRemoveMany',
                    ids.length == 1 ? {'id': ids.single} : {'ids': ids},
                  ),
                  onEditClip: _openClipEditor,
                ),
            ],
          ],
        ),
      ),
    );
  }
}
