import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design_tokens.dart';
import '../../core/error_message.dart';
import '../../core/host_strings.dart';
import '../../plugins/saved_download_files.dart';
import '../../plugins/source_downloads.dart';
import '../../shared/widgets/gallery_card_view.dart';
import '../../shared/widgets/wow_card_selection_drag.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_deck_motion.dart';
import '../../shared/widgets/wow_selection_bar.dart';
import 'download_management.dart';
import 'gallery_viewer.dart';
import 'local_media_viewer.dart';
import 'primary_navigation.dart';
import 'record_selection_preview.dart';
import 'source_branding.dart';
import 'source_local_scope.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

String downloadStatus(String status) => switch (status) {
  'queued' => HostStrings.messages.queued,
  'running' => HostStrings.messages.running,
  'paused' => HostStrings.messages.paused,
  'completed' => HostStrings.messages.completed,
  'failed' => HostStrings.messages.failed,
  'cancelled' => HostStrings.messages.cancelled,
  _ => status,
};

String _filterLabel(DownloadFilter filter) => switch (filter) {
  DownloadFilter.all => ht('hDownloadFilterAll'),
  DownloadFilter.active => ht('hDownloadFilterActive'),
  DownloadFilter.paused => HostStrings.messages.paused,
  DownloadFilter.failed => HostStrings.messages.failed,
  DownloadFilter.completed => HostStrings.messages.completed,
};

Color? _filterDotColor(BuildContext context, DownloadFilter filter) {
  final tokens = WowDesignTokens.of(context);
  final scheme = Theme.of(context).colorScheme;
  return switch (filter) {
    DownloadFilter.all => null,
    DownloadFilter.active => scheme.primary,
    DownloadFilter.paused => tokens.warning,
    DownloadFilter.failed => tokens.danger,
    DownloadFilter.completed => tokens.success,
  };
}

class SourceDownloadScreen extends ConsumerStatefulWidget {
  const SourceDownloadScreen({super.key});
  @override
  ConsumerState<SourceDownloadScreen> createState() =>
      _SourceDownloadScreenState();
}

class _DownloadQuery {
  String query = '';
  DownloadFilter filter = DownloadFilter.all;
  bool grid = false;
}

class _DownloadFlightEntry {
  _DownloadFlightEntry({
    required this.id,
    required this.controller,
    required this.widget,
  });

  final int id;
  final AnimationController controller;
  final Widget widget;
}

class _SourceDownloadScreenState extends ConsumerState<SourceDownloadScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final _queries = <String?, _DownloadQuery>{};
  final _query = TextEditingController();
  final _scroll = ScrollController();
  final _cards = <String, BuildContext>{};
  final _sweep = WowCardSelectionSweep();
  bool _requestingMediaAccess = false;
  int _thumbnailRevision = 0;
  final _busy = <String>{};
  String? _instanceId;
  bool _scopeReady = false;
  bool _batchBusy = false;
  Completer<void>? _resumed;
  final _selectedIds = <String>{};
  List<SourceDownload> _lastSelectedSnapshot = const [];
  final _capsuleKey = GlobalKey();
  final _overlay = OverlayPortalController();
  final _flights = <_DownloadFlightEntry>[];
  final _flightRevision = ValueNotifier<int>(0);
  int _nextFlightId = 0;
  late final _capsulePulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final _selectionBarMotion = AnimationController(
    vsync: this,
    duration: WowDesignTokens.standardMotion,
    reverseDuration: const Duration(milliseconds: 200),
  );
  bool _selectionBarVisible = false;

  _DownloadQuery get _view =>
      _queries.putIfAbsent(_instanceId, _DownloadQuery.new);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumed?.complete();
      _resumed = null;
      if (mounted) setState(() => _thumbnailRevision++);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = SourceLocalScope.maybeOf(context)?.instanceId;
    if (!_scopeReady || id != _instanceId) {
      _scopeReady = true;
      _instanceId = id;
      _selectedIds.clear();
      _lastSelectedSnapshot = const [];
      _selectionBarVisible = false;
      _selectionBarMotion.value = 0;
      _sweep.end();
      _query.text = _view.query;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resumed?.complete();
    _resumed = null;
    for (final entry in _flights) {
      entry.controller.dispose();
    }
    _flights.clear();
    _flightRevision.dispose();
    _capsulePulse.dispose();
    _selectionBarMotion.dispose();
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  bool _pageCurrent(String? scope) =>
      mounted && _instanceId == scope && PrimaryPageScope.isActive(context);

  bool _active(String? scope) => _pageCurrent(scope) && _foreground;

  Future<void> _awaitForeground() async {
    if (!mounted || _foreground) return;
    await (_resumed ??= Completer<void>()).future;
    // Apply any pending page/scope rebuild before validating the recipient.
    if (mounted) await WidgetsBinding.instance.endOfFrame;
  }

  void _message(String message) {
    if (!_active(_instanceId)) return;
    showWowToast(context, message);
  }

  void _syncSelectionBar(bool show, {required bool reduceMotion}) {
    if (_selectionBarVisible == show) return;
    _selectionBarVisible = show;
    if (reduceMotion) {
      _selectionBarMotion.value = show ? 1 : 0;
      return;
    }
    if (show) {
      unawaited(_selectionBarMotion.forward());
    } else {
      unawaited(_selectionBarMotion.reverse());
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool Function()? current,
  }) async {
    final scope = _instanceId;
    try {
      await action();
    } catch (error) {
      if (!_pageCurrent(scope)) return;
      await _awaitForeground();
      if (!_active(scope) || current?.call() == false) return;
      final key =
          error is PlatformException && error.code.startsWith('saved_file_')
          ? switch (error.code) {
              'saved_file_unsupported' => 'hDownloadFileUnsupported',
              'saved_file_no_receiver' => 'hDownloadNoReceiver',
              'saved_file_inactive' => 'hDownloadTargetChanged',
              _ => 'hDownloadFileUnavailable',
            }
          : error is DownloadTargetException
          ? error.messageKey
          : null;
      _message(key == null ? sourceError(error) : ht(key));
    }
  }

  Future<void> _action(
    SourceDownloadQueue queue,
    SourceDownload task,
    String action,
  ) async {
    if (!_busy.add(task.id)) return;
    setState(() {});
    final scope = _instanceId;
    final sourceContext = queue.registry.browseSessionContext(
      task.ref.work.instanceId,
    );
    bool contextCurrent() {
      final latest = queue.taskListenable(task.id).value;
      return _active(scope) &&
          ref.read(sourceDownloadsProvider).asData?.value == queue &&
          queue.registry.browseSessionContext(task.ref.work.instanceId) ==
              sourceContext &&
          latest != null &&
          latest.ref == task.ref;
    }

    bool current() {
      final latest = queue.taskListenable(task.id).value;
      return contextCurrent() &&
          latest?.status == task.status &&
          latest?.localUri == task.localUri;
    }

    try {
      await _run(
        () async {
          switch (action) {
            case 'viewLocal':
              final localUri = task.localUri;
              if (task.status != 'completed' ||
                  localUri == null ||
                  !SavedDownloadFiles.supportedUri(localUri)) {
                throw PlatformException(code: 'saved_file_unsupported');
              }
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => LocalSavedMediaViewer(
                    localUri: localUri,
                    title: task.fileName,
                    mimeType: task.mimeType,
                    workRef: task.ref.work,
                    task: task,
                  ),
                ),
              );
            case 'work':
            case 'media':
              final target = await locateDownload(
                queue.registry,
                task,
                media: action == 'media',
                current: current,
              );
              if (!mounted || !current()) return;
              if (action == 'work') {
                await context.push(workPath(task.ref.work));
              } else {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => SourceMediaViewer(
                      queue.registry,
                      target.work,
                      target.index,
                      applyBookmark: false,
                      initialVariantId: task.ref.variantId,
                    ),
                  ),
                );
              }
            case 'open':
            case 'share':
              final box = context.findRenderObject() as RenderBox?;
              final result = await const SavedDownloadFiles().perform(
                task,
                share: action == 'share',
                current: current,
                origin: box == null
                    ? null
                    : box.localToGlobal(Offset.zero) & box.size,
              );
              // Android can report a chooser result before onResume. The file
              // service already released its lease; keep only the scoped result.
              await _awaitForeground();
              if (!current()) return;
              _message(switch (result) {
                'opened' => ht('hDownloadOpenRequested'),
                'shared' => ht('hDownloadShareSelected'),
                'cancelled' => ht('hDownloadShareCancelled'),
                'unknown' => ht('hDownloadShareUnknown'),
                _ => ht('hDownloadTargetChanged'),
              });
            case 'remove':
              final confirmed = await showWowConfirmDialog(
                context: context,
                title: ht('hDownloadRemoveRecord'),
                message: ht('hDownloadRecordOnly'),
                confirmLabel: ht('hDownloadRemoveRecord'),
                destructive: true,
              );
              if (confirmed == true && current()) {
                await queue.removeRecord(task.id);
              }
            default:
              await queue.action(task.id, action);
          }
        },
        current: switch (action) {
          'pause' || 'retry' || 'cancel' => contextCurrent,
          _ => current,
        },
      );
    } finally {
      _busy.remove(task.id);
      if (mounted) setState(() {});
    }
  }

  void _spawnFlight({
    required SourceDownload task,
    required Rect cardRect,
    required Offset capsuleCenter,
    required double capsuleAngle,
    required bool selected,
  }) {
    final id = _nextFlightId++;
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    late final _DownloadFlightEntry entry;
    entry = _DownloadFlightEntry(
      id: id,
      controller: controller,
      widget: KeyedSubtree(
        key: ValueKey('download-flight-$id'),
        child: WowSelectionCardFlight(
          controller: controller,
          cardRect: cardRect,
          capsuleCenter: capsuleCenter,
          capsuleAngle: capsuleAngle,
          selected: selected,
          thumbnail: _DownloadThumbnail(task: task),
        ),
      ),
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _flights.remove(entry);
        controller.dispose();
        if (_flights.isEmpty && _overlay.isShowing) {
          _overlay.hide();
        }
        _flightRevision.value++;
      }
    });
    _flights.add(entry);
    if (!_overlay.isShowing) _overlay.show();
    _flightRevision.value++;
    unawaited(controller.forward(from: 0));
  }

  void _setSelected(SourceDownload task, bool adding) {
    if (_batchBusy ||
        !_pageCurrent(_instanceId) ||
        _selectedIds.contains(task.id) == adding) {
      return;
    }
    final count = _selectedIds.length;
    final index = adding ? count : _selectedIds.toList().indexOf(task.id);
    setState(() {
      if (adding) {
        _selectedIds.add(task.id);
      } else {
        _selectedIds.remove(task.id);
      }
    });
    if (MediaQuery.disableAnimationsOf(context)) return;
    final thumbnailBox = _cards[task.id]?.findRenderObject();
    final overlayBox = Overlay.of(context).context.findRenderObject();
    final capsuleBox = _capsuleKey.currentContext?.findRenderObject();
    if (thumbnailBox is! RenderBox ||
        !thumbnailBox.hasSize ||
        overlayBox is! RenderBox ||
        !overlayBox.hasSize) {
      return;
    }
    final cardRect =
        thumbnailBox.localToGlobal(Offset.zero, ancestor: overlayBox) &
        thumbnailBox.size;
    final target = capsuleBox is RenderBox && capsuleBox.hasSize
        ? capsuleBox.localToGlobal(
            capsuleBox.size.center(Offset.zero),
            ancestor: overlayBox,
          )
        : Offset(
            (overlayBox.size.width -
                        math.min(overlayBox.size.width - 24, 520)) /
                    2 +
                45,
            overlayBox.size.height -
                MediaQuery.viewPaddingOf(context).bottom -
                42,
          );
    final slot = capsuleSlotGeometry(
      index,
      math.min(3, count + (adding ? 1 : 0)),
    );
    _spawnFlight(
      task: task,
      cardRect: cardRect,
      capsuleCenter: target + slot.offset,
      capsuleAngle: slot.angle,
      selected: adding,
    );
    if (adding) unawaited(_capsulePulse.forward(from: 0));
  }

  void _beginSelection(SourceDownload task) {
    if (_batchBusy || !_pageCurrent(_instanceId)) return;
    _sweep.begin(task.id, selecting: !_selectedIds.contains(task.id));
    HapticFeedback.mediumImpact();
    _setSelected(task, _sweep.selecting);
  }

  void _extendSelection(Offset position, Map<String, SourceDownload> visible) {
    final hit = _sweep.visit(
      position,
      _cards.entries
          .where(
            (entry) =>
                visible.containsKey(entry.key) && !_busy.contains(entry.key),
          )
          .map((entry) => (entry.key, wowSelectionCardBounds(entry.value))),
    );
    if (hit == null) return;
    HapticFeedback.selectionClick();
    _setSelected(visible[hit]!, _sweep.selecting);
  }

  Future<void> _requestThumbnailAccess(SourceDownload task) async {
    if (_requestingMediaAccess || !_active(_instanceId)) return;
    _requestingMediaAccess = true;
    try {
      await _run(() => const SavedDownloadFiles().requestThumbnailAccess(task));
    } finally {
      _requestingMediaAccess = false;
      if (mounted) setState(() => _thumbnailRevision++);
    }
  }

  Future<void> _previewSelection(
    SourceDownloadQueue queue,
    List<SourceDownload> selected,
  ) async {
    if (!_pageCurrent(_instanceId)) return;
    final scope = _instanceId;
    await showRecordSelectionPreview(
      context,
      capsuleKey: _capsuleKey,
      items: selected,
      title: (item) => item.fileName,
      media: (item) => _DownloadThumbnail(task: item),
      onDeselect: (item) {
        if (!mounted ||
            scope != _instanceId ||
            (PrimaryPageScope.maybeOf(context)?.selected == false) ||
            !identical(
              ref.read(sourceDownloadsProvider).asData?.value,
              queue,
            )) {
          return;
        }
        setState(() => _selectedIds.remove(item.id));
      },
    );
  }

  static bool _canBatch(SourceDownload task, String action) => switch (action) {
    'retry' => const {'failed', 'paused', 'cancelled'}.contains(task.status),
    'pause' => const {'queued', 'running'}.contains(task.status),
    'remove' => const {
      'completed',
      'failed',
      'cancelled',
    }.contains(task.status),
    _ => false,
  };

  Future<void> _batch(
    SourceDownloadQueue queue,
    List<SourceDownload> rows,
    String action,
  ) async {
    if (_batchBusy) return;
    final scope = _instanceId;
    final targets = [
      for (final row in rows)
        if (_canBatch(row, action) && !_busy.contains(row.id))
          (row, queue.registry.browseSessionContext(row.ref.work.instanceId)),
    ];
    if (targets.isEmpty) return;
    bool intact() =>
        _active(scope) &&
        identical(ref.read(sourceDownloadsProvider).asData?.value, queue);
    bool eligible(SourceDownload row, String generation) {
      final latest = queue.taskListenable(row.id).value;
      return intact() &&
          latest != null &&
          latest.ref == row.ref &&
          queue.registry.browseSessionContext(row.ref.work.instanceId) ==
              generation &&
          _canBatch(latest, action);
    }

    setState(() => _batchBusy = true);
    try {
      if (action == 'remove') {
        final confirmed = await showWowConfirmDialog(
          context: context,
          title: ht('hDownloadRemoveRecord'),
          message: ht('hDownloadRecordOnly'),
          confirmLabel: ht('hDownloadRemoveRecord'),
          destructive: true,
        );
        if (!confirmed || targets.any((item) => !eligible(item.$1, item.$2))) {
          return;
        }
        await _run(
          () => queue.removeRecords(targets.map((item) => item.$1.id)),
        );
        if (_pageCurrent(scope)) {
          _selectedIds.removeWhere(
            (id) => queue.taskListenable(id).value == null,
          );
        }
      } else {
        for (final (row, generation) in targets) {
          if (!intact()) break;
          if (eligible(row, generation)) {
            await _run(() => queue.action(row.id, action));
          }
        }
      }
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Widget _buildPersistenceBanner(BuildContext context, String message) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Material(
        color: tokens.danger.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
          side: BorderSide(color: tokens.danger.withValues(alpha: 0.36)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded, color: tokens.danger, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchToolbar(
    BuildContext context,
    _DownloadQuery query,
    List<SourceDownload> tasks,
    bool selecting,
    bool reduceMotion,
  ) {
    final tokens = WowDesignTokens.of(context);
    Widget toolButton({
      required String tooltip,
      required VoidCallback? onPressed,
      required Widget icon,
    }) => Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: icon,
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: WowSearchBar(
              fieldKey: const ValueKey('download-query'),
              controller: _query,
              hintText: ht('hDownloadFilenameQuery'),
              onChanged: (value) => setState(() {
                query.query = value;
                _selectedIds.clear();
              }),
            ),
          ),
          const SizedBox(width: 8),
          toolButton(
            tooltip: ht(query.grid ? 'hDownloadListView' : 'hDownloadGridView'),
            onPressed: () => setState(() => query.grid = !query.grid),
            icon: AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : WowDesignTokens.fastMotion,
              transitionBuilder: (child, anim) => ScaleTransition(
                scale: Tween<double>(begin: 0.82, end: 1).animate(anim),
                child: FadeTransition(opacity: anim, child: child),
              ),
              child: Icon(
                query.grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                key: ValueKey(query.grid),
                size: 21,
              ),
            ),
          ),
          if (!selecting) ...[
            const SizedBox(width: 6),
            toolButton(
              tooltip: ht('hDownloadSelectRecords'),
              onPressed: tasks.isEmpty || _batchBusy
                  ? null
                  : () => setState(
                      () => _selectedIds.addAll(
                        tasks.reversed.map((item) => item.id),
                      ),
                    ),
              icon: const Icon(Icons.select_all_rounded, size: 21),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterRow(
    BuildContext context,
    _DownloadQuery query,
    Map<DownloadFilter, int> filterCounts,
    int filteredCount,
    int scopedCount,
    bool reduceMotion,
  ) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          key: const ValueKey('download-status-filter'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              for (final filter in DownloadFilter.values) ...[
                _StatusFilterPill(
                  key: ValueKey('download-filter-${filter.name}'),
                  label: _filterLabel(filter),
                  count: filterCounts[filter] ?? 0,
                  selected: query.filter == filter,
                  dotColor: _filterDotColor(context, filter),
                  reduceMotion: reduceMotion,
                  onTap: () {
                    if (query.filter == filter) return;
                    setState(() {
                      query.filter = filter;
                      _selectedIds.clear();
                    });
                  },
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
          child: Text(
            ht('hDownloadFilteredCount', [filteredCount, scopedCount]),
            key: const ValueKey('download-result-count'),
            style: theme.textTheme.labelSmall?.copyWith(color: tokens.muted),
          ),
        ),
      ],
    );
  }

  Widget _buildContextualActions(
    BuildContext context,
    SourceDownloadQueue queue,
    List<SourceDownload> scoped,
    String? instanceId,
    bool hasPaused,
    bool hasFailed,
    bool hasCompleted,
    bool reduceMotion,
  ) {
    final tokens = WowDesignTokens.of(context);
    final visible = hasPaused || hasFailed || hasCompleted;
    return AnimatedSize(
      duration: reduceMotion ? Duration.zero : WowDesignTokens.standardMotion,
      curve: WowDesignTokens.emphasizedDecelerate,
      alignment: Alignment.topCenter,
      child: visible
          ? Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (hasFailed)
                    _QueueActionPill(
                      icon: Icons.replay_rounded,
                      label: ht('hRetryAllFailures661'),
                      accent: tokens.danger,
                      onPressed: () =>
                          _run(() => queue.retryFailed(instanceId: instanceId)),
                    ),
                  if (hasPaused)
                    _QueueActionPill(
                      icon: Icons.play_arrow_rounded,
                      label: ht('hResumePendingDownloads264'),
                      accent: tokens.warning,
                      onPressed: () => _run(() async {
                        for (final task in scoped.where(
                          (t) => t.status == 'paused',
                        )) {
                          await queue.action(task.id, 'retry');
                        }
                        await queue.pump();
                      }),
                    ),
                  if (hasCompleted)
                    _QueueActionPill(
                      icon: Icons.cleaning_services_outlined,
                      label: ht('hRemoveCompletedRecords385'),
                      accent: null,
                      onPressed: () => _run(
                        () => queue.clearCompleted(instanceId: instanceId),
                      ),
                    ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    _DownloadQuery query,
    bool hasAnyScoped,
  ) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: tokens.surface,
              shape: BoxShape.circle,
              border: Border.all(color: tokens.border),
            ),
            child: Icon(
              hasAnyScoped
                  ? Icons.filter_alt_off_outlined
                  : Icons.download_done_rounded,
              color: tokens.muted,
              size: 26,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            ht(
              hasAnyScoped
                  ? 'hDownloadNoMatches'
                  : 'hDownloadTasksWillAppearHere529',
            ),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(color: tokens.text),
          ),
          const SizedBox(height: 6),
          Text(
            ht('hDownloadRecordOnly'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          if (hasAnyScoped) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                query.query = '';
                query.filter = DownloadFilter.all;
                _query.clear();
                _selectedIds.clear();
              }),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: Text(isZh ? '重置筛选' : 'Reset filters'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final instanceId = _instanceId;
    return SourceScaffold(
      title: ht('hIngestionQueueTitle'),
      index: 3,
      body: ref
          .watch(sourceDownloadsProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, stack) => SourceFailure(
              error,
              retry: () => ref.invalidate(sourceDownloadsProvider),
            ),
            data: (queue) => ValueListenableBuilder<List<SourceDownload>>(
              valueListenable: queue,
              builder: (context, allTasks, child) {
                final scoped = instanceId == null
                    ? allTasks
                    : allTasks
                          .where((t) => t.ref.work.instanceId == instanceId)
                          .toList();
                var activeCount = 0;
                var pausedCount = 0;
                var failedCount = 0;
                var completedCount = 0;
                for (final task in scoped) {
                  switch (task.status) {
                    case 'queued' || 'running':
                      activeCount++;
                    case 'paused':
                      pausedCount++;
                    case 'failed':
                      failedCount++;
                    case 'completed':
                      completedCount++;
                  }
                }
                final filterCounts = <DownloadFilter, int>{
                  DownloadFilter.all: scoped.length,
                  DownloadFilter.active: activeCount,
                  DownloadFilter.paused: pausedCount,
                  DownloadFilter.failed: failedCount,
                  DownloadFilter.completed: completedCount,
                };
                final query = _view;
                final search = query.query.trim().toLowerCase();
                final tasks = scoped
                    .where(
                      (t) =>
                          query.filter.includes(t) &&
                          t.fileName.toLowerCase().contains(search),
                    )
                    .toList();
                final byId = {for (final task in tasks) task.id: task};
                final selected = [
                  for (final id in _selectedIds)
                    if (byId[id] case final task?) task,
                ];
                final selecting = selected.isNotEmpty;
                if (selecting) _lastSelectedSnapshot = selected;
                final pageSelected =
                    PrimaryPageScope.maybeOf(context)?.selected ?? true;
                final reduceMotion = MediaQuery.disableAnimationsOf(context);
                final keyboardOpen =
                    MediaQuery.viewInsetsOf(context).bottom > 0;
                final showSelectionBar =
                    selecting && pageSelected && !keyboardOpen;
                _syncSelectionBar(showSelectionBar, reduceMotion: reduceMotion);

                final headers = <Widget>[
                  if (queue.persistenceError != null)
                    _buildPersistenceBanner(
                      context,
                      renderHostStatus(queue.persistenceError!),
                    ),
                  _buildSearchToolbar(
                    context,
                    query,
                    tasks,
                    selecting,
                    reduceMotion,
                  ),
                  _buildFilterRow(
                    context,
                    query,
                    filterCounts,
                    tasks.length,
                    scoped.length,
                    reduceMotion,
                  ),
                  _buildContextualActions(
                    context,
                    queue,
                    scoped,
                    instanceId,
                    pausedCount > 0,
                    failedCount > 0,
                    completedCount > 0,
                    reduceMotion,
                  ),
                  if (tasks.isEmpty)
                    _buildEmptyState(context, query, scoped.isNotEmpty),
                ];

                final positions = <String, int>{
                  for (var i = 0; i < tasks.length; i++)
                    tasks[i].id: headers.length + tasks.length - 1 - i,
                };
                Widget row(int index, {required bool card}) {
                  final task = tasks[tasks.length - 1 - index];
                  return WowCardSelectionTarget(
                    key: ValueKey(task.id),
                    id: task.id,
                    cards: _cards,
                    child: _DownloadRow(
                      queue,
                      task.id,
                      card: card,
                      selected: _selectedIds.contains(task.id),
                      selecting: selecting,
                      onSelect: () =>
                          _setSelected(task, !_selectedIds.contains(task.id)),
                      onHold: () => _beginSelection(task),
                      thumbnailRevision: _thumbnailRevision,
                      onAuthorize: _requestThumbnailAccess,
                      busy: _batchBusy || _busy.contains(task.id),
                      action: (task, value) => _action(queue, task, value),
                    ),
                  );
                }

                final padding = wowScrollPadding(
                  context,
                  EdgeInsets.only(bottom: selecting ? 88 : 20),
                );
                final Widget content = AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : WowDesignTokens.fastMotion,
                  switchInCurve: WowDesignTokens.emphasizedDecelerate,
                  switchOutCurve: Curves.easeOut,
                  child: !query.grid
                      ? ListView.builder(
                          controller: _scroll,
                          key: PageStorageKey(
                            'downloads:${instanceId ?? 'all'}',
                          ),
                          padding: padding,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: headers.length + tasks.length,
                          findChildIndexCallback: (key) =>
                              key is ValueKey<String>
                              ? positions[key.value]
                              : null,
                          itemBuilder: (_, index) => index < headers.length
                              ? headers[index]
                              : row(index - headers.length, card: false),
                        )
                      : CustomScrollView(
                          controller: _scroll,
                          key: PageStorageKey(
                            'download-gallery:${instanceId ?? 'all'}',
                          ),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          slivers: [
                            SliverList.list(children: headers),
                            GalleryCardSliver(
                              settings: const {'layout': 'grid'},
                              itemCount: tasks.length,
                              itemKey: (index) =>
                                  tasks[tasks.length - 1 - index].id,
                              cardBuilder: (_, index, _) =>
                                  row(index, card: true),
                            ),
                            SliverPadding(padding: padding),
                          ],
                        ),
                );

                final barItems = selecting ? selected : _lastSelectedSnapshot;

                return PopScope(
                  canPop: !selecting || !pageSelected,
                  onPopInvokedWithResult: (didPop, _) {
                    if (!didPop && !_batchBusy && selecting && pageSelected) {
                      setState(_selectedIds.clear);
                    }
                  },
                  child: OverlayPortal(
                    controller: _overlay,
                    overlayChildBuilder: (_) => IgnorePointer(
                      child: ValueListenableBuilder<int>(
                        valueListenable: _flightRevision,
                        builder: (context, _, _) => Stack(
                          children: [
                            if (pageSelected)
                              for (final entry in _flights) entry.widget,
                          ],
                        ),
                      ),
                    ),
                    child: WowCardSelectionDragRegion(
                      active: () => _sweep.active && !_batchBusy,
                      onMove: (position) => _extendSelection(position, byId),
                      onFinish: _sweep.end,
                      scrollController: _scroll,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          content,
                          AnimatedBuilder(
                            animation: _selectionBarMotion,
                            builder: (context, _) {
                              final raw = _selectionBarMotion.value;
                              if ((!showSelectionBar && raw == 0) ||
                                  barItems.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              final curved = WowDesignTokens
                                  .emphasizedDecelerate
                                  .transform(raw.clamp(0.0, 1.0));
                              return Positioned(
                                left: WowDesignTokens.space12,
                                right: WowDesignTokens.space12,
                                bottom:
                                    10 +
                                    MediaQuery.viewPaddingOf(context).bottom,
                                child: IgnorePointer(
                                  ignoring: !showSelectionBar,
                                  child: Transform.translate(
                                    offset: Offset(0, 84 * (1 - curved)),
                                    child: Opacity(
                                      opacity: curved.clamp(0.0, 1.0),
                                      child: WowSelectionNavigation(
                                        child: WowSelectionBar(
                                          previewKey: const ValueKey(
                                            'download-selection-capsule',
                                          ),
                                          closeKey: const ValueKey(
                                            'download-selection-close',
                                          ),
                                          capsuleKey: _capsuleKey,
                                          capsulePulse: _capsulePulse,
                                          previewLabel: ht(
                                            'hSelectionSelectedCount',
                                            [barItems.length],
                                          ),
                                          capsule: WowSelectionCards(
                                            count: barItems.length,
                                            thumbnailBuilder: (_, index) =>
                                                _DownloadThumbnail(
                                                  key: ValueKey(
                                                    barItems[index].id,
                                                  ),
                                                  task: barItems[index],
                                                ),
                                          ),
                                          onOpenPreview:
                                              _batchBusy || !showSelectionBar
                                              ? null
                                              : () => _previewSelection(
                                                  queue,
                                                  barItems,
                                                ),
                                          onClear:
                                              _batchBusy || !showSelectionBar
                                              ? null
                                              : () => setState(
                                                  _selectedIds.clear,
                                                ),
                                          onSelectAll:
                                              _batchBusy || !showSelectionBar
                                              ? null
                                              : () => setState(
                                                  () => _selectedIds.addAll(
                                                    tasks.reversed.map(
                                                      (item) => item.id,
                                                    ),
                                                  ),
                                                ),
                                          actions: [
                                            for (final (action, label, icon)
                                                in [
                                                  (
                                                    'remove',
                                                    'hDownloadRemoveRecord',
                                                    Icons
                                                        .delete_outline_rounded,
                                                  ),
                                                  (
                                                    'retry',
                                                    'hRetryContinue660',
                                                    Icons.replay_rounded,
                                                  ),
                                                  (
                                                    'pause',
                                                    'hPause618',
                                                    Icons.pause_rounded,
                                                  ),
                                                ])
                                              if (barItems.any(
                                                (task) =>
                                                    _canBatch(task, action),
                                              ))
                                                WowSelectionAction(
                                                  label: ht(label),
                                                  icon: icon,
                                                  destructive:
                                                      action == 'remove',
                                                  onPressed:
                                                      _batchBusy ||
                                                          !showSelectionBar
                                                      ? null
                                                      : () => _batch(
                                                          queue,
                                                          barItems,
                                                          action,
                                                        ),
                                                ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
    );
  }
}

class _StatusFilterPill extends StatelessWidget {
  const _StatusFilterPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.dotColor,
    required this.reduceMotion,
    required this.onTap,
    super.key,
  });

  final String label;
  final int count;
  final bool selected;
  final Color? dotColor;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final accent = dotColor ?? scheme.primary;
    final bg = selected ? accent.withValues(alpha: 0.16) : tokens.surface;
    final border = selected ? accent.withValues(alpha: 0.65) : tokens.border;
    final fg = selected ? accent : tokens.text;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
          child: AnimatedContainer(
            duration: reduceMotion ? Duration.zero : WowDesignTokens.fastMotion,
            curve: WowDesignTokens.standardEasing,
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
              border: Border.all(color: border, width: selected ? 1.25 : 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dotColor != null) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: count > 0 || selected
                          ? dotColor
                          : dotColor!.withValues(alpha: 0.4),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  HostStrings.number(count),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected ? fg.withValues(alpha: 0.9) : tokens.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QueueActionPill extends StatelessWidget {
  const _QueueActionPill({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final Color? accent;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final bg = accent == null
        ? tokens.surface
        : accent!.withValues(alpha: 0.13);
    final border = accent == null
        ? tokens.border
        : accent!.withValues(alpha: 0.38);
    final fg = accent ?? tokens.text;
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow(
    this.queue,
    this.id, {
    required this.action,
    required this.busy,
    required this.card,
    required this.selected,
    required this.selecting,
    required this.onSelect,
    required this.onHold,
    required this.thumbnailRevision,
    required this.onAuthorize,
  });
  final SourceDownloadQueue queue;
  final String id;
  final bool busy;
  final bool card, selected, selecting;
  final VoidCallback onSelect, onHold;
  final int thumbnailRevision;
  final ValueChanged<SourceDownload> onAuthorize;
  final void Function(SourceDownload, String) action;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ValueListenableBuilder<SourceDownload?>(
      valueListenable: queue.taskListenable(id),
      builder: (context, task, child) {
        if (task == null) return const SizedBox.shrink();
        return _DownloadTaskItem(
          queue: queue,
          task: task,
          card: card,
          selected: selected,
          selecting: selecting,
          busy: busy,
          thumbnailRevision: thumbnailRevision,
          onSelect: onSelect,
          onHold: onHold,
          onAuthorize: onAuthorize,
          action: action,
        );
      },
    );
  }
}

class _DownloadTaskItem extends StatefulWidget {
  const _DownloadTaskItem({
    required this.queue,
    required this.task,
    required this.card,
    required this.selected,
    required this.selecting,
    required this.busy,
    required this.thumbnailRevision,
    required this.onSelect,
    required this.onHold,
    required this.onAuthorize,
    required this.action,
  });

  final SourceDownloadQueue queue;
  final SourceDownload task;
  final bool card, selected, selecting, busy;
  final int thumbnailRevision;
  final VoidCallback onSelect, onHold;
  final ValueChanged<SourceDownload> onAuthorize;
  final void Function(SourceDownload, String) action;

  @override
  State<_DownloadTaskItem> createState() => _DownloadTaskItemState();
}

class _DownloadTaskItemState extends State<_DownloadTaskItem> {
  bool _justCompleted = false;
  Timer? _celebrationTimer;

  @override
  void didUpdateWidget(covariant _DownloadTaskItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id != widget.task.id) {
      _celebrationTimer?.cancel();
      _justCompleted = false;
      return;
    }
    if (oldWidget.task.status != 'completed' &&
        widget.task.status == 'completed') {
      _celebrationTimer?.cancel();
      _justCompleted = true;
      _celebrationTimer = Timer(const Duration(milliseconds: 950), () {
        if (mounted) setState(() => _justCompleted = false);
      });
    } else if (widget.task.status != 'completed' && _justCompleted) {
      _celebrationTimer?.cancel();
      _justCompleted = false;
    }
  }

  @override
  void dispose() {
    _celebrationTimer?.cancel();
    super.dispose();
  }

  Widget _buildMenu(SourceDownload task, {bool glass = false}) {
    final inLibrary =
        widget.queue.registry.loadedDatabase?.readLibraryItem(task.ref.work) !=
        null;
    final hasDirectPause =
        !widget.card && (task.status == 'queued' || task.status == 'running');
    final hasDirectRetry =
        (!widget.card &&
            const {'failed', 'paused', 'cancelled'}.contains(task.status)) ||
        (widget.card && const {'failed', 'paused'}.contains(task.status));
    final menu = PopupMenuButton<String>(
      enabled: !widget.busy,
      padding: EdgeInsets.zero,
      iconSize: 20,
      icon: Icon(Icons.more_vert_rounded, color: glass ? Colors.white : null),
      onSelected: (value) => widget.action(task, value),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'work',
          child: Text(
            inLibrary
                ? ht('hIngestionOpenLocalWork')
                : ht('hIngestionOpenSourceWork'),
          ),
        ),
        if (task.status == 'completed' &&
            (task.ref.variantId != null || task.ref.id != task.ref.work.id))
          PopupMenuItem(
            value: 'media',
            child: Text(ht('hIngestionLocateSourceMedia')),
          ),
        if (task.status == 'completed') ...[
          PopupMenuItem(
            value: 'open',
            child: Text(ht('hIngestionOpenExternalFile')),
          ),
          PopupMenuItem(value: 'share', child: Text(ht('hDownloadShareFile'))),
        ],
        if (!hasDirectRetry &&
            const {'failed', 'paused', 'cancelled'}.contains(task.status))
          PopupMenuItem(value: 'retry', child: Text(ht('hRetryContinue660'))),
        if (!hasDirectPause &&
            const {'queued', 'running'}.contains(task.status))
          PopupMenuItem(value: 'pause', child: Text(ht('hPause618'))),
        if (task.status != 'completed')
          PopupMenuItem(value: 'cancel', child: Text(ht('hCancel393'))),
        if (const {'completed', 'failed', 'cancelled'}.contains(task.status))
          PopupMenuItem(
            value: 'remove',
            child: Text(ht('hDownloadRemoveRecord')),
          ),
      ],
    );
    if (!glass) return menu;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.46),
        shape: BoxShape.circle,
      ),
      child: SizedBox(width: 36, height: 36, child: menu),
    );
  }

  Widget? _buildPrimaryListAction(
    BuildContext context,
    SourceDownload task,
    Color color,
    bool reduceMotion,
  ) {
    final tokens = WowDesignTokens.of(context);
    if (task.status == 'queued' || task.status == 'running') {
      return IconButton(
        key: ValueKey('primary-pause-${task.id}'),
        tooltip: ht('hPause618'),
        constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
        padding: EdgeInsets.zero,
        onPressed: widget.busy ? null : () => widget.action(task, 'pause'),
        icon: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.pause_rounded, size: 18, color: color),
        ),
      );
    }
    if (task.status == 'paused' ||
        task.status == 'failed' ||
        task.status == 'cancelled') {
      final icon = task.status == 'paused'
          ? Icons.play_arrow_rounded
          : Icons.replay_rounded;
      return IconButton(
        key: ValueKey('primary-retry-${task.id}'),
        tooltip: ht('hRetryContinue660'),
        constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
        padding: EdgeInsets.zero,
        onPressed: widget.busy ? null : () => widget.action(task, 'retry'),
        icon: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      );
    }
    if (_justCompleted) {
      return Padding(
        key: ValueKey('primary-done-${task.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Icon(
          Icons.check_circle_rounded,
          size: 22,
          color: tokens.success,
        ),
      );
    }
    return null;
  }

  Widget? _buildMediaTypeBadge(SourceDownload task) {
    final isVideo = task.mimeType.startsWith('video/');
    final isAnim =
        task.format == 'gif' ||
        task.mimeType == 'image/gif' ||
        task.mimeType == 'application/zip';
    if (!isVideo && !isAnim) return null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: isVideo
            ? const Icon(
                Icons.play_arrow_rounded,
                size: 12,
                color: Colors.white,
              )
            : const Text(
                'GIF',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final source = widget.queue.registry.store.metadata(
      task.ref.work.instanceId,
    );
    final sourceName = source?.name ?? ht('hDownloadSourceUnavailable');
    final errorMessage = task.error == null
        ? null
        : ErrorMessage.fromJson(
            task.errorDetails ?? ErrorMessage.capture(task.error!).toJson(),
            task.error!,
          ).render(
            catalog: widget
                .queue
                .registry
                .messageCatalogs[task.errorDetails?['pluginId']],
          );
    final color = _downloadProgressColor(context, task.status);
    final progress = task.status == 'completed'
        ? 1.0
        : task.progress.isFinite
        ? task.progress.clamp(0.0, 1.0)
        : 0.0;
    final selectionColor = theme.colorScheme.primary;

    final thumbnail = _DownloadThumbnail(
      key: ValueKey((task.localUri, task.status == 'completed')),
      task: task,
      revision: widget.thumbnailRevision,
      onAuthorize: widget.selecting || widget.busy
          ? null
          : () => widget.onAuthorize(task),
    );
    final mediaBadge = _buildMediaTypeBadge(task);

    final selectionOverlay = IgnorePointer(
      child: AnimatedOpacity(
        opacity: widget.selected ? 1 : 0,
        duration: reduceMotion ? Duration.zero : WowDesignTokens.fastMotion,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: selectionColor.withValues(alpha: 0.16),
                border: Border.all(color: selectionColor, width: 2),
                borderRadius: BorderRadius.circular(
                  WowDesignTokens.controlRadius,
                ),
              ),
            ),
            Positioned(
              left: 6,
              top: 6,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selectionColor,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 4,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: theme.colorScheme.onPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (widget.card) {
      final isRunning = task.status == 'running';
      final isActive = isRunning || task.status == 'queued';
      final isAlert = task.status == 'paused' || task.status == 'failed';
      return AnimatedScale(
        scale: widget.selected ? 0.965 : 1.0,
        duration: reduceMotion ? Duration.zero : WowDesignTokens.fastMotion,
        curve: WowDesignTokens.standardEasing,
        child: Semantics(
          selected: widget.selecting ? widget.selected : null,
          value: progress > 0 ? '${(progress * 100).round()}%' : null,
          child: GalleryWorkCard(
            title: task.fileName,
            creator: Row(
              children: [
                _DownloadSourceMark(
                  instanceId: task.ref.work.instanceId,
                  label: sourceName,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    sourceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ),
              ],
            ),
            mediaAspectRatio: 4 / 3,
            media: Stack(
              fit: StackFit.expand,
              children: [
                thumbnail,
                IgnorePointer(
                  child: _DownloadLiquid(
                    progress: progress,
                    color: color,
                    status: task.status,
                    justCompleted: _justCompleted,
                  ),
                ),
                if (isActive && !widget.selecting)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.56),
                          borderRadius: BorderRadius.circular(
                            WowDesignTokens.pillRadius,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          child: Text(
                            isRunning && progress > 0
                                ? '${(progress * 100).round()}%'
                                : downloadStatus(task.status),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (isAlert && !widget.selecting)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: Material(
                      color: color.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(
                        WowDesignTokens.pillRadius,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: widget.busy
                            ? null
                            : () => widget.action(task, 'retry'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                task.status == 'paused'
                                    ? Icons.play_arrow_rounded
                                    : Icons.replay_rounded,
                                size: 13,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                downloadStatus(task.status),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_justCompleted && !widget.selecting)
                  IgnorePointer(
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0.65, end: 1.0),
                        duration: reduceMotion
                            ? Duration.zero
                            : WowDesignTokens.standardMotion,
                        curve: WowDesignTokens.emphasizedDecelerate,
                        builder: (context, value, child) =>
                            Transform.scale(scale: value, child: child),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: tokens.success.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (mediaBadge != null && !widget.selecting)
                  Positioned(right: 6, bottom: 6, child: mediaBadge),
                selectionOverlay,
              ],
            ),
            onTap: widget.busy
                ? null
                : widget.selecting
                ? widget.onSelect
                : () => widget.action(
                    task,
                    task.status == 'completed' ? 'viewLocal' : 'work',
                  ),
            onLongPress: widget.busy ? null : widget.onHold,
            topTrailing: widget.selecting
                ? null
                : _buildMenu(task, glass: true),
            metadata: [
              if (errorMessage != null)
                Text(
                  errorMessage,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.danger,
                  ),
                )
              else if (task.status != 'completed')
                _DownloadStatusPill(
                  status: task.status,
                  progress: progress,
                  color: color,
                ),
            ],
          ),
        ),
      );
    }

    final primaryAction = widget.selecting
        ? null
        : _buildPrimaryListAction(context, task, color, reduceMotion);
    final isActiveList = task.status == 'running' || task.status == 'queued';
    final cardBorderColor = widget.selected ? selectionColor : tokens.border;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: AnimatedScale(
        scale: widget.selected ? 0.98 : 1.0,
        duration: reduceMotion ? Duration.zero : WowDesignTokens.fastMotion,
        curve: WowDesignTokens.standardEasing,
        child: Theme(
          data: theme.copyWith(
            cardTheme: CardThemeData(
              color: tokens.surface,
              elevation: 0,
              margin: const EdgeInsets.all(4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
                side: BorderSide(
                  color: cardBorderColor,
                  width: widget.selected ? 1.5 : 1,
                ),
              ),
            ),
          ),
          child: Semantics(
            selected: widget.selecting ? widget.selected : null,
            child: GalleryCardView(
              settings: const {'layout': 'list', 'showMediaBadges': false},
              media: ClipRRect(
                borderRadius: BorderRadius.circular(
                  WowDesignTokens.controlRadius,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    thumbnail,
                    if (isActiveList && !widget.selecting)
                      IgnorePointer(
                        child: _DownloadThumbnailProgress(
                          progress: progress,
                          running: task.status == 'running',
                          color: color,
                          reduceMotion: reduceMotion,
                        ),
                      ),
                    if (mediaBadge != null && !isActiveList)
                      Positioned(right: 4, bottom: 4, child: mediaBadge),
                    selectionOverlay,
                  ],
                ),
              ),
              title: task.fileName,
              pageCount: 1,
              onTap: widget.busy
                  ? null
                  : widget.selecting
                  ? widget.onSelect
                  : () => widget.action(
                      task,
                      task.status == 'completed' ? 'viewLocal' : 'work',
                    ),
              onLongPress: widget.busy ? null : widget.onHold,
              timestamps: [
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _DownloadSourceMark(
                          instanceId: task.ref.work.instanceId,
                          label: sourceName,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            sourceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    _DownloadStatusPill(
                      status: task.status,
                      progress: progress,
                      color: color,
                    ),
                  ],
                ),
                if (errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.danger.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        errorMessage,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.danger,
                        ),
                      ),
                    ),
                  ),
              ],
              listTrailing: widget.selecting
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedSwitcher(
                          duration: reduceMotion
                              ? Duration.zero
                              : WowDesignTokens.fastMotion,
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: Tween<double>(
                              begin: 0.78,
                              end: 1.0,
                            ).animate(anim),
                            child: FadeTransition(opacity: anim, child: child),
                          ),
                          child: primaryAction ?? const SizedBox.shrink(),
                        ),
                        _buildMenu(task),
                      ],
                    ),
              listFooter: _DownloadListProgress(
                progress: progress,
                color: color,
                status: task.status,
                justCompleted: _justCompleted,
                reduceMotion: reduceMotion,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DownloadSourceMark extends ConsumerWidget {
  const _DownloadSourceMark({required this.instanceId, required this.label});
  final String instanceId;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = galleryBadgeColor(context, ref, instanceId);
    final trimmed = label.trim();
    final glyph = trimmed.isEmpty
        ? '?'
        : trimmed.characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: 16,
        height: 16,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: accent.withValues(alpha: 0.45), width: 0.8),
        ),
        child: Text(
          glyph,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: accent,
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            height: 1.0,
          ),
        ),
      ),
    );
  }
}

class _DownloadStatusPill extends StatelessWidget {
  const _DownloadStatusPill({
    required this.status,
    required this.progress,
    required this.color,
  });

  final String status;
  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = switch (status) {
      'running' => Icons.downloading_rounded,
      'queued' => Icons.schedule_rounded,
      'paused' => Icons.pause_circle_outline_rounded,
      'failed' => Icons.error_outline_rounded,
      'completed' => Icons.check_circle_outline_rounded,
      'cancelled' => Icons.cancel_outlined,
      _ => Icons.circle_outlined,
    };
    final label = status == 'running' && progress > 0
        ? '${downloadStatus(status)} ${(progress * 100).round()}%'
        : downloadStatus(status);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadThumbnailProgress extends StatelessWidget {
  const _DownloadThumbnailProgress({
    required this.progress,
    required this.running,
    required this.color,
    required this.reduceMotion,
  });

  final double progress;
  final bool running;
  final Color color;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.34),
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: progress),
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: WowDesignTokens.standardEasing,
          builder: (context, value, _) => SizedBox(
            width: 34,
            height: 34,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CircularProgressIndicator(
                  strokeWidth: 2.8,
                  value: running && value > 0 ? value : (running ? null : 0),
                  color: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.25),
                ),
                if (running && value > 0)
                  Center(
                    child: Text(
                      '${(value * 100).round()}',
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                else if (!running)
                  const Center(
                    child: Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color _downloadProgressColor(BuildContext context, String status) {
  final theme = Theme.of(context).colorScheme;
  final tokens = WowDesignTokens.of(context);
  return switch (status) {
    'completed' => tokens.success,
    'paused' => tokens.warning,
    'failed' => tokens.danger,
    'running' => theme.primary,
    _ => theme.outline,
  };
}

class _DownloadListProgress extends StatelessWidget {
  const _DownloadListProgress({
    required this.progress,
    required this.color,
    required this.status,
    required this.justCompleted,
    required this.reduceMotion,
  });
  final double progress;
  final Color color;
  final String status;
  final bool justCompleted;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    if (status == 'completed' && !justCompleted) {
      return const SizedBox.shrink();
    }
    final track = color.withValues(alpha: 0.18);
    if (status == 'running') {
      return SizedBox(
        height: 3.5,
        child: Stack(
          fit: StackFit.expand,
          children: [
            LinearProgressIndicator(
              minHeight: 3.5,
              value: progress > 0 ? progress : null,
              color: color,
              backgroundColor: track,
            ),
            if (!reduceMotion && progress > 0)
              _ProgressSheen(color: color, progress: progress),
          ],
        ),
      );
    }
    if (status == 'completed' && justCompleted) {
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 1.0, end: 0.0),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 420),
        curve: Curves.easeOut,
        builder: (context, opacity, _) => Opacity(
          opacity: opacity,
          child: SizedBox(
            height: 3.5 * opacity,
            child: ColoredBox(color: color),
          ),
        ),
      );
    }
    return SizedBox(
      height: 3,
      child: ColoredBox(
        color: track,
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: progress,
          child: ColoredBox(color: color),
        ),
      ),
    );
  }
}

class _ProgressSheen extends StatefulWidget {
  const _ProgressSheen({required this.color, required this.progress});
  final Color color;
  final double progress;

  @override
  State<_ProgressSheen> createState() => _ProgressSheenState();
}

class _ProgressSheenState extends State<_ProgressSheen>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1.0,
  );

  @override
  void didUpdateWidget(covariant _ProgressSheen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress > oldWidget.progress && !_controller.isAnimating) {
      unawaited(_controller.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if (!_controller.isAnimating) return const SizedBox.shrink();
        final t = Curves.easeOutCubic.transform(_controller.value);
        final x = -1.4 + t * 2.8;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(x - 0.35, 0),
              end: Alignment(x + 0.35, 0),
              colors: [
                Colors.white.withValues(alpha: 0),
                Colors.white.withValues(alpha: 0.45 * (1 - t * 0.4)),
                Colors.white.withValues(alpha: 0),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _DownloadLiquid extends StatefulWidget {
  const _DownloadLiquid({
    required this.progress,
    required this.color,
    required this.status,
    required this.justCompleted,
  });
  final double progress;
  final Color color;
  final String status;
  final bool justCompleted;

  @override
  State<_DownloadLiquid> createState() => _DownloadLiquidState();
}

class _DownloadLiquidState extends State<_DownloadLiquid>
    with TickerProviderStateMixin {
  late final _level = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    value: widget.progress,
  );
  late final _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
    value: 1.0,
  );
  late final _visibility = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    value: widget.status == 'completed' ? 0.0 : 1.0,
  );

  bool _reduceMotion = false;

  void _triggerRipple() {
    if (_reduceMotion || widget.status != 'running') return;
    unawaited(_ripple.forward(from: 0));
  }

  void _syncVisibility({bool initial = false}) {
    final running = widget.status == 'running';
    final shouldShow = widget.status != 'completed';
    final targetOpacity = shouldShow ? (running ? 1.0 : 0.72) : 0.0;
    if (initial || _reduceMotion) {
      _visibility.value = targetOpacity;
    } else {
      unawaited(
        _visibility.animateTo(
          targetOpacity,
          duration: shouldShow
              ? WowDesignTokens.fastMotion
              : const Duration(milliseconds: 360),
          curve: WowDesignTokens.standardEasing,
        ),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _level.value = widget.progress;
      _ripple.value = 1.0;
    }
    _syncVisibility(initial: true);
  }

  @override
  void didUpdateWidget(covariant _DownloadLiquid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) {
      if (_reduceMotion) {
        _level.value = widget.progress;
      } else {
        unawaited(
          _level.animateTo(
            widget.progress,
            duration: const Duration(milliseconds: 360),
            curve: WowDesignTokens.emphasizedDecelerate,
          ),
        );
        _triggerRipple();
      }
    }
    if (oldWidget.status != widget.status ||
        oldWidget.justCompleted != widget.justCompleted) {
      _syncVisibility();
      if (widget.status == 'running' && oldWidget.status != 'running') {
        _triggerRipple();
      }
    }
  }

  @override
  void dispose() {
    _level.dispose();
    _ripple.dispose();
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: const ValueKey('download-liquid-progress'),
      painter: _DownloadLiquidPainter(
        level: _level,
        ripple: _ripple,
        visibility: _visibility,
        color: widget.color,
        running: widget.status == 'running' && !_reduceMotion,
      ),
    ),
  );
}

class _DownloadLiquidPainter extends CustomPainter {
  _DownloadLiquidPainter({
    required this.level,
    required this.ripple,
    required this.visibility,
    required this.color,
    required this.running,
  }) : super(repaint: Listenable.merge([level, ripple, visibility]));

  final Animation<double> level;
  final Animation<double> ripple;
  final Animation<double> visibility;
  final Color color;
  final bool running;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = visibility.value;
    final progress = level.value;
    if (opacity <= 0.005 || progress <= 0 || size.isEmpty) return;
    final waterline = size.height * (1 - progress);
    final settle = 1.0 - Curves.easeOut.transform(ripple.value) * 0.45;
    final amplitude = running
        ? math.min(6.0, size.height * 0.055) *
              math.sin(math.pi * progress.clamp(0.05, 0.95)) *
              settle
        : 0.0;
    final phaseShift = (progress * 3.2 + ripple.value * 1.4) * 2 * math.pi;

    double surface(double t) =>
        waterline +
        amplitude * math.sin(t * 2.2 * math.pi - phaseShift) +
        amplitude * 0.3 * math.cos(t * 3.8 * math.pi + phaseShift * 0.9);

    final crest = Path()..moveTo(0, surface(0));
    final fill = Path()..moveTo(0, surface(0));
    for (var step = 1; step <= 24; step++) {
      final t = step / 24;
      final y = surface(t);
      crest.lineTo(size.width * t, y);
      fill.lineTo(size.width * t, y);
    }
    fill
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.drawPath(
      fill,
      Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color.withValues(alpha: 0.16 * opacity),
                color.withValues(alpha: 0.44 * opacity),
              ],
            ).createShader(
              Rect.fromLTWH(
                0,
                waterline,
                size.width,
                size.height - waterline + 1,
              ),
            ),
    );
    canvas.drawPath(
      crest,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = color.withValues(alpha: 0.82 * opacity),
    );
  }

  @override
  bool shouldRepaint(_DownloadLiquidPainter oldDelegate) =>
      oldDelegate.level != level ||
      oldDelegate.ripple != ripple ||
      oldDelegate.visibility != visibility ||
      oldDelegate.color != color ||
      oldDelegate.running != running;
}

class _DownloadThumbnail extends StatefulWidget {
  const _DownloadThumbnail({
    required this.task,
    this.revision = 0,
    this.onAuthorize,
    super.key,
  });
  final SourceDownload task;
  final int revision;
  final VoidCallback? onAuthorize;

  @override
  State<_DownloadThumbnail> createState() => _DownloadThumbnailState();
}

class _DownloadThumbnailState extends State<_DownloadThumbnail> {
  late var _bytes = const SavedDownloadFiles().thumbnail(widget.task);

  @override
  void didUpdateWidget(covariant _DownloadThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.task;
    final after = widget.task;
    if (oldWidget.revision != widget.revision ||
        before.id != after.id ||
        before.localUri != after.localUri ||
        (before.status == 'completed') != (after.status == 'completed')) {
      _bytes = const SavedDownloadFiles().thumbnail(after);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mimeType = widget.task.mimeType;
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          mimeType.startsWith('video/')
              ? Icons.movie_outlined
              : mimeType.startsWith('image/')
              ? Icons.image_outlined
              : Icons.insert_drive_file_outlined,
        ),
      ),
    );
    return FutureBuilder<SavedDownloadThumbnail>(
      future: _bytes,
      builder: (_, snapshot) {
        final value = snapshot.data;
        if (value?.needsMediaAccess == true && widget.onAuthorize != null) {
          return ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Center(
              child: IconButton(
                tooltip: ht('hDownloadAuthorizeThumbnail'),
                onPressed: widget.onAuthorize,
                icon: const Icon(Icons.photo_library_outlined),
              ),
            ),
          );
        }
        final bytes = value?.bytes;
        return bytes == null
            ? fallback
            : Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback,
              );
      },
    );
  }
}
