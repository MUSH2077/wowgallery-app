import 'work_selection_overlay.dart';
import '../../shared/widgets/gallery_density.dart';
import '../../core/haptics.dart';
import '../../shared/widgets/motion/wow_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../library/library_providers.dart';
import '../../plugins/gallery_continuation.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import 'gallery_detail_preview.dart';
import 'gallery_sequence.dart';
import 'gallery_scroll_restore.dart';
import 'source_branding.dart';
import 'source_widgets.dart';

part 'timeline_grid.dart';

/// Groups works by local calendar day or month for `media_timeline` layout.
class TimelineDateGroup {
  const TimelineDateGroup({
    required this.key,
    required this.label,
    required this.works,
  });

  final String key;
  final String label;
  final List<SourceWork> works;
}

Object? _timelineDateValue(SourceWork work) =>
    work.data['timestampKind'] == 'unknown'
    ? null
    : work.data['postedAt'] ?? work.data['savedAt'];

DateTime? _timelineTimestamp(SourceWork work) {
  final raw = _timelineDateValue(work);
  if (raw == null) return null;
  return DateTime.tryParse('$raw');
}

/// Infers whether a generic work list is predominantly chronological so
/// algorithmic/ranking feeds keep server order (`'none'`) while chronological
/// timelines (local library, following, favorites) get sticky date headers.
String inferTimelineGroupBy(List<SourceWork> works) {
  final dates = <DateTime>[];
  for (final work in works) {
    final parsed = _timelineTimestamp(work);
    if (parsed != null) dates.add(parsed.toLocal());
  }
  if (dates.isEmpty || dates.length * 2 < works.length) return 'none';
  if (dates.length < 2) return 'day';
  var descOk = 0;
  var ascOk = 0;
  final pairs = dates.length - 1;
  for (var i = 0; i < pairs; i++) {
    final a = DateTime(dates[i].year, dates[i].month, dates[i].day);
    final b = DateTime(dates[i + 1].year, dates[i + 1].month, dates[i + 1].day);
    if (!a.isBefore(b)) descOk++;
    if (!a.isAfter(b)) ascOk++;
  }
  final threshold = (pairs * 0.8).ceil();
  return (descOk >= threshold || ascOk >= threshold) ? 'day' : 'none';
}

/// Resolves declarative [SourceEntryPresentation] layout presets and
/// `layoutConfig` parameters into host gallery display settings without
/// clobbering explicit user overrides.
Map<String, dynamic>? resolveDeclarativeDisplayOverrides(
  SourceEntryPresentation? presentation, {
  required Map<String, dynamic> currentDisplay,
  required Set<String> userOverrideKeys,
}) {
  final preset = presentation?.layoutPreset;
  if (preset == null) return null;
  final resolved = <String, dynamic>{...currentDisplay};
  var changed = false;

  if (!userOverrideKeys.contains('layout')) {
    final mappedLayout = switch (preset) {
      'feed_post' => 'post',
      'editorial_masonry' =>
        currentDisplay['layout'] == 'image' ? 'image' : 'masonry',
      'media_timeline' => 'timeline',
      _ => null,
    };
    if (mappedLayout != null && resolved['layout'] != mappedLayout) {
      resolved['layout'] = mappedLayout;
      changed = true;
    }
  }

  final declaredColumns = presentation?.columns;
  if (declaredColumns != null &&
      declaredColumns >= 1 &&
      !userOverrideKeys.any(
        const {
          'columns',
          'columnsPortrait',
          'columnWidth',
          'densityPortrait',
        }.contains,
      )) {
    final clamped = declaredColumns.clamp(1, 6);
    if (resolved['columnsPortrait'] != clamped) {
      resolved['columnsPortrait'] = clamped;
      changed = true;
    }
    if (resolved.containsKey('columns') && resolved['columns'] != clamped) {
      resolved['columns'] = clamped;
      changed = true;
    }
  }

  return changed ? resolved : null;
}

/// Responsive column count for `media_timeline` given a base phone density.
int resolveTimelineColumns(BuildContext context, int base) {
  final clamped = base.clamp(2, 5);
  final width = MediaQuery.sizeOf(context).width;
  if (width >= WowDesignTokens.expandedBreakpoint) {
    return (clamped + 2).clamp(4, 6);
  }
  if (width >= WowDesignTokens.compactBreakpoint) {
    return (clamped + 1).clamp(3, 6);
  }
  return clamped;
}

/// Exposes the active pinch-scaled column count to descendant timeline slivers.
class TimelineColumnsScope extends InheritedWidget {
  const TimelineColumnsScope({
    required this.columns,
    required super.child,
    super.key,
  });

  final int columns;

  static int? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TimelineColumnsScope>()
      ?.columns;

  @override
  bool updateShouldNotify(TimelineColumnsScope oldWidget) =>
      columns != oldWidget.columns;
}

List<TimelineDateGroup> groupWorksForTimeline(
  List<SourceWork> works, {
  required String groupBy,
  DateTime? now,
}) => _groupWorksForTimeline(works, groupBy: groupBy, now: now);

List<TimelineDateGroup> _groupWorksForTimeline(
  List<SourceWork> works, {
  required String groupBy,
  DateTime? now,
  Map<Object, (String, String)>? dates,
  void Function(String key, int index)? assigned,
}) {
  if (groupBy == 'none') {
    if (assigned != null) {
      for (var i = 0; i < works.length; i++) {
        assigned('all', i);
      }
    }
    return works.isEmpty
        ? const []
        : [TimelineDateGroup(key: 'all', label: '', works: works)];
  }
  final clock = (now ?? DateTime.now()).toLocal();
  final today = DateTime(clock.year, clock.month, clock.day);
  final yesterday = DateTime(clock.year, clock.month, clock.day - 1);
  final locale = HostStrings.locale.languageCode;
  final buckets = <String, List<SourceWork>>{};
  final labels = <String, String>{};
  DateFormat? monthFormat, dayFormat, fullFormat;

  for (final work in works) {
    final value = _timelineDateValue(work);
    final cached = dates?[value];
    if (cached != null) {
      final bucket = buckets.putIfAbsent(cached.$1, () => []);
      assigned?.call(cached.$1, bucket.length);
      bucket.add(work);
      labels[cached.$1] = cached.$2;
      continue;
    }
    final parsed = _timelineTimestamp(work);
    final String key;
    final String label;
    if (parsed == null) {
      key = 'undated';
      label = ht('hTimelineUndated');
    } else {
      final local = parsed.toLocal();
      if (groupBy == 'month') {
        key = '${local.year}-${local.month.toString().padLeft(2, '0')}';
        label =
            labels[key] ??
            (monthFormat ??= DateFormat.yMMMM(locale)).format(local);
      } else {
        final day = DateTime(local.year, local.month, local.day);
        key =
            '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
        if (day == today) {
          label = ht('hTimelineToday');
        } else if (day == yesterday) {
          label = ht('hTimelineYesterday');
        } else if (day.year == today.year) {
          label =
              labels[key] ??
              (dayFormat ??= DateFormat.MMMd(locale)).format(local);
        } else {
          label =
              labels[key] ??
              (fullFormat ??= DateFormat.yMMMd(locale)).format(local);
        }
      }
    }
    if (value != null) dates?[value] = (key, label);
    final bucket = buckets.putIfAbsent(key, () => []);
    assigned?.call(key, bucket.length);
    bucket.add(work);
    labels[key] = label;
  }

  return [
    for (final entry in buckets.entries)
      TimelineDateGroup(
        key: entry.key,
        label: labels[entry.key]!,
        works: entry.value,
      ),
  ];
}

String formatMediaDuration(num? durationMs) {
  if (durationMs == null || durationMs <= 0) return '';
  final totalSeconds = (durationMs / 1000).round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

/// Builds Google Photos / Apple Photos style sticky date-grouped tight square
/// grid slivers for entries declaring `layoutPreset: 'media_timeline'`.
List<Widget> buildMediaTimelineSlivers({
  required BuildContext context,
  required SourceRegistry registry,
  required String instanceId,
  required List<Map<String, dynamic>> items,
  required SourceEntryPresentation presentation,
  required int columns,
  String? previewContext,
  Future<List<WorkRef>> Function()? loadMore,
  bool Function()? hasMore,
  GalleryContinuation Function()? continuation,
  Future<void> Function()? resume,
  Iterable<WorkRef> Function()? loadedRefs,
  Iterable<SourceWork> Function()? loadedWorks,
  bool Function(WorkRef)? isAllowed,
}) {
  final works = items
      .map((item) => SourceWork.fromJson(instanceId, item))
      .map(registry.gallery.present)
      .where((work) => !registry.hidden(work))
      .toList();
  if (works.isEmpty) return const [];

  final sequence = GalleryWorkSequence(
    instanceId,
    works.map((w) => w.ref),
    loadMore: loadMore,
    hasMore: hasMore,
    continuation: continuation,
    resume: resume,
    loadedRefs: loadedRefs,
    loadedWorks: loadedWorks ?? () => works,
    isAllowed:
        isAllowed ??
        (ref) => !registry.hidden(works.firstWhere((w) => w.id == ref.id)),
  );

  return [
    buildWorkTimelineSliver(
      context: context,
      registry: registry,
      works: works,
      sequence: sequence,
      columns: columns,
      groupBy: presentation.groupBy,
      edgeToEdge: presentation.edgeToEdge,
      showDurationBadge: presentation.showDurationBadge,
      previewContextForWork: previewContext == null
          ? null
          : (_) => previewContext,
    ),
  ];
}

/// Builds a single sticky date-grouped tight square grid sliver from already
/// constructed [SourceWork] items so host library, mixed feed, and any source
/// can share the exact same timeline engine.
Widget buildWorkTimelineSliver({
  required BuildContext context,
  required SourceRegistry registry,
  required List<SourceWork> works,
  required GalleryWorkSequence sequence,
  required int columns,
  required String groupBy,
  bool edgeToEdge = true,
  bool showDurationBadge = true,
  String? Function(WorkRef)? previewContextForWork,
  Widget Function(SourceWork, bool)? imageBuilder,
  Widget Function(SourceWork, Widget)? cardWrapper,
  void Function(SourceWork)? workTap,
  void Function(SourceWork, GalleryDetailRouteData)? workNavigate,
  VoidCallback? onOpening,
  bool Function(SourceWork)? isSeen,
  void Function(SourceWork)? creatorTap,
}) {
  if (works.isEmpty) {
    return const SliverToBoxAdapter(child: SizedBox.shrink());
  }
  // Automatically zoom day headers into monthly clusters at high density
  // (>= 5 columns), mirroring Google Photos / Apple Photos timeline zoom.
  final effectiveGroupBy = groupBy == 'day' && columns >= 5 ? 'month' : groupBy;
  return TimelineGrid(
    works: works,
    groupBy: effectiveGroupBy,
    columns: columns.clamp(2, 6),
    horizontalPad: edgeToEdge ? WowDesignTokens.space2 : WowDesignTokens.space8,
    tileBuilder: (work) {
      final tile = _TimelineTile(
        registry: registry,
        work: work,
        sequence: sequence,
        previewContext: previewContextForWork?.call(work.ref),
        showDurationBadge: showDurationBadge,
        imageBuilder: imageBuilder,
        workTap: workTap,
        workNavigate: workNavigate,
        onOpening: onOpening,
        seen: isSeen?.call(work),
        creatorTap: creatorTap,
      );
      return cardWrapper == null ? tile : cardWrapper(work, tile);
    },
  );
}

class _TimelineTile extends ConsumerWidget {
  const _TimelineTile({
    required this.registry,
    required this.work,
    required this.sequence,
    required this.showDurationBadge,
    this.previewContext,
    this.imageBuilder,
    this.workTap,
    this.workNavigate,
    this.onOpening,
    this.seen,
    this.creatorTap,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final GalleryWorkSequence sequence;
  final bool showDurationBadge;
  final String? previewContext;
  final Widget Function(SourceWork, bool)? imageBuilder;
  final void Function(SourceWork)? workTap;
  final void Function(SourceWork, GalleryDetailRouteData)? workNavigate;
  final VoidCallback? onOpening;
  final bool? seen;
  final void Function(SourceWork)? creatorTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brandColors = SourceBrandColors.resolve(
      Theme.of(context),
      ref.watch(sourceBrandingProvider(work.instanceId)).asData?.value,
    );
    final pillBackground = brandColors.background.withValues(alpha: 0.90);
    final pillForeground = sourceContrast(
      brandColors.background,
      preferred: brandColors.foreground,
    );
    final pillBorder = brandColors.foreground.withValues(alpha: 0.55);
    final firstMedia = work.mediaItems.firstOrNull;
    final isVideo = firstMedia?.kind == SourceMediaKind.video;
    final settings = registry.gallery.display(work.instanceId);
    final duration =
        showDurationBadge &&
            isVideo &&
            settings['showVideoDuration'] != false &&
            settings['showMediaBadges'] != false
        ? formatMediaDuration(firstMedia?.durationMs)
        : '';
    final imported = ref
        .watch(localFavoritesProvider)
        .asData
        ?.value
        .find(work.ref);
    final starred = imported?.starred == true;

    return ClipRRect(
      borderRadius: BorderRadius.circular(WowDesignTokens.tileRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          SourceWorkCard(
            registry,
            work,
            key: ValueKey((work.instanceId, work.id, 'timeline')),
            fixed: true,
            seen: seen,
            sequence: sequence,
            imageOverride: imageBuilder?.call(work, true),
            onOpen: workTap == null ? null : () => workTap!(work),
            onCreatorTap: creatorTap == null ? null : () => creatorTap!(work),
            onMediaOpening: onOpening,
            previewContext: previewContext,
            displayOverride: const {
              'layout': 'image',
              'showTitle': false,
              'showCreator': false,
              'showSourceBadge': false,
              'showLocalStatus': false,
              'showMediaBadges': false,
              'showTime': false,
              'coverFit': 'cover',
            },
            onDetailNavigate: workNavigate == null
                ? (data) => context.push(workPath(work.ref), extra: data)
                : (data) => workNavigate!(work, data),
          ),
          if (starred)
            Positioned(
              left: 6,
              bottom: 6,
              child: IgnorePointer(
                child: WowCardStatusIcon(
                  Icons.star_rounded,
                  color: brandColors.foreground,
                  size: 14,
                ),
              ),
            ),
          if (isVideo && duration.isNotEmpty)
            Positioned(
              right: 5,
              bottom: 5,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: pillBackground,
                    border: Border.all(color: pillBorder),
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.pillRadius,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      duration,
                      style: TextStyle(
                        color: pillForeground,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else if (!isVideo && work.pageCount > 1)
            Positioned(
              right: 5,
              top: 5,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: pillBackground,
                    border: Border.all(color: pillBorder),
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.pillRadius,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      '${work.pageCount}',
                      style: TextStyle(
                        color: pillForeground,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Wraps a media timeline scroll view with two-finger pinch-to-scale density
/// switching and a transient glass HUD badge without interfering with single-
/// finger vertical scrolling or horizontal tab swiping.
class TimelinePinchScaleWrapper extends StatefulWidget {
  const TimelinePinchScaleWrapper({
    this.grid,
    required this.enabled,
    required this.columns,
    required this.baseColumns,
    required this.onColumnsChanged,
    required this.child,
    this.minColumns = 2,
    this.maxColumns = 5,
    super.key,
  });

  final bool enabled;
  final int columns;
  final int baseColumns;
  final GridPinchConfig? grid;
  final int minColumns;
  final int maxColumns;
  final ValueChanged<int> onColumnsChanged;
  final Widget child;

  @override
  State<TimelinePinchScaleWrapper> createState() =>
      _TimelinePinchScaleWrapperState();
}

class _TimelinePinchScaleWrapperState extends State<TimelinePinchScaleWrapper> {
  static const double _zoomInRatio = 1.24;
  static const double _zoomOutRatio = 0.80;
  static const double _minBaselineSpan = 16;

  final Map<int, Offset> _pointers = {};
  double? _baselineDistance;
  bool _hudVisible = false;
  Timer? _hudTimer;

  double? _currentDistance() {
    if (_pointers.length != 2) return null;
    final positions = _pointers.values.toList(growable: false);
    return (positions[0] - positions[1]).distance;
  }

  void _flashHud() {
    _hudTimer?.cancel();
    if (!_hudVisible && mounted) {
      setState(() => _hudVisible = true);
    }
    _hudTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _hudVisible = false);
    });
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    final span = _currentDistance();
    _baselineDistance = span != null && span >= _minBaselineSpan ? span : null;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.position;
    if (_pointers.length != 2) return;
    final span = _currentDistance();
    if (span == null) return;
    final baseline = _baselineDistance;
    if (baseline == null || baseline < _minBaselineSpan) {
      if (span >= _minBaselineSpan) _baselineDistance = span;
      return;
    }
    final ratio = span / baseline;
    if (ratio >= _zoomInRatio) {
      _baselineDistance = span;
      final next = (widget.baseColumns - 1).clamp(
        widget.minColumns,
        widget.maxColumns,
      );
      if (next != widget.baseColumns) {
        WowHaptics.selectionClick();
        widget.onColumnsChanged(next);
      }
      _flashHud();
    } else if (ratio <= _zoomOutRatio) {
      _baselineDistance = span;
      final next = (widget.baseColumns + 1).clamp(
        widget.minColumns,
        widget.maxColumns,
      );
      if (next != widget.baseColumns) {
        WowHaptics.selectionClick();
        widget.onColumnsChanged(next);
      }
      _flashHud();
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    _pointers.remove(event.pointer);
    final span = _currentDistance();
    _baselineDistance = span != null && span >= _minBaselineSpan ? span : null;
  }

  @override
  void didUpdateWidget(covariant TimelinePinchScaleWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _pointers.clear();
      _baselineDistance = null;
      _hudTimer?.cancel();
      _hudVisible = false;
      return;
    }
    if (oldWidget.enabled && oldWidget.columns != widget.columns) {
      _flashHud();
    }
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      final grid = widget.grid;
      if (grid == null || !grid.available) return widget.child;
      return GalleryPinch(
        config: grid,
        canStart: () {
          final selection = WorkSelectionScope.readOf(context);
          return selection == null ||
              !(selection.active ||
                  selection.isDragSelecting ||
                  selection.previewOpen);
        },
        child: widget.child,
      );
    }
    HostStrings.bind(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced ? Duration.zero : WowDesignTokens.fastMotion;
    return TimelineColumnsScope(
      columns: widget.columns,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerEnd,
        onPointerCancel: _handlePointerEnd,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            Positioned(
              top: WowDesignTokens.space12,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AnimatedOpacity(
                    opacity: _hudVisible ? 1 : 0,
                    duration: duration,
                    curve: Curves.easeOut,
                    child: AnimatedScale(
                      scale: _hudVisible ? 1 : 0.92,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: WowGlassSurface(
                        key: const Key('timeline-density-hud'),
                        borderRadius: BorderRadius.circular(
                          WowDesignTokens.pillRadius,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: WowDesignTokens.space12,
                          vertical: WowDesignTokens.space8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.grid_view_rounded,
                              size: 15,
                              color: WowDesignTokens.of(context).accent,
                            ),
                            const SizedBox(width: WowDesignTokens.space4),
                            Text(
                              ht('hTimelineColumns', [widget.columns]),
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ],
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
    );
  }
}

/// Google Photos / Apple Photos style rounded cover card grid for collections
/// (`layoutPreset: 'album_grid'` or `directory_browser`).
class AlbumGridSliver extends StatelessWidget {
  const AlbumGridSliver({
    required this.registry,
    required this.instanceId,
    required this.collections,
    required this.presentation,
    required this.onTap,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final List<Map<String, dynamic>> collections;
  final SourceEntryPresentation presentation;
  final ValueChanged<Map<String, dynamic>> onTap;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final baseColumns = presentation.columns ?? 2;
    final columns = width >= WowDesignTokens.expandedBreakpoint
        ? (baseColumns + 2).clamp(3, 5)
        : width >= WowDesignTokens.compactBreakpoint
        ? (baseColumns + 1).clamp(2, 4)
        : baseColumns.clamp(2, 3);
    final aspect = presentation.aspectRatio;

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        WowDesignTokens.space16,
        WowDesignTokens.space8,
        WowDesignTokens.space16,
        WowDesignTokens.space24,
      ),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: WowDesignTokens.space16,
          crossAxisSpacing: WowDesignTokens.space12,
          // Square/configured cover + compact 2-line caption underneath.
          childAspectRatio: (aspect * 0.78).clamp(0.55, 1.3),
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final collection = collections[index];
          return _AlbumCoverCard(
            registry: registry,
            instanceId: instanceId,
            collection: collection,
            coverAspectRatio: aspect,
            onTap: () => onTap(collection),
          );
        }, childCount: collections.length),
      ),
    );
  }
}

class _AlbumCoverCard extends StatefulWidget {
  const _AlbumCoverCard({
    required this.registry,
    required this.instanceId,
    required this.collection,
    required this.coverAspectRatio,
    required this.onTap,
  });

  final SourceRegistry registry;
  final String instanceId;
  final Map<String, dynamic> collection;
  final double coverAspectRatio;
  final VoidCallback onTap;

  @override
  State<_AlbumCoverCard> createState() => _AlbumCoverCardState();
}

class _AlbumCoverCardState extends State<_AlbumCoverCard> {
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final name = '${widget.collection['name'] ?? ''}';
    final count = widget.collection['count'];
    final coverAssetId = widget.collection['coverAssetId'] as String?;
    final coverWorkId =
        (widget.collection['coverWorkId'] as String?) ?? coverAssetId;

    Widget fallbackCover() => DecoratedBox(
      decoration: BoxDecoration(color: tokens.subtle),
      child: Center(
        child: Icon(
          widget.collection['kind'] == 'folder'
              ? Icons.folder_rounded
              : Icons.photo_library_outlined,
          size: 36,
          color: tokens.muted,
        ),
      ),
    );

    return WowSpringPress(
      key: ValueKey('album-card:${widget.collection['id']}'),
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AspectRatio(
              aspectRatio: widget.coverAspectRatio,
              child: Material(
                color: tokens.subtle,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
                  side: BorderSide(color: tokens.border, width: 0.5),
                ),
                child: coverAssetId != null && coverWorkId != null
                    ? SourceImage(
                        registry: widget.registry,
                        ref: AssetRef(
                          WorkRef(widget.instanceId, coverWorkId),
                          coverAssetId,
                          quality: 'thumbnail',
                        ),
                        fit: BoxFit.cover,
                        loadingPlaceholder: fallbackCover(),
                        failureBuilder: (_) => fallbackCover(),
                      )
                    : fallbackCover(),
              ),
            ),
          ),
          const SizedBox(height: WowDesignTokens.space8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (count != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                ht('hAlbumItemCount', [count]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Apple Photos / Google Photos style photo detail layout with full-bleed
/// media, a floating glass action bar, and a swipe-up inspector drawer.
class PhotoInspectorDetailView extends StatelessWidget {
  const PhotoInspectorDetailView({
    required this.work,
    required this.media,
    required this.information,
    this.onStar,
    this.starred = false,
    this.onEdit,
    this.onShare,
    this.onOriginTap,
    this.onMore,
    super.key,
  });

  final SourceWork work;
  final Widget media;
  final List<Widget> information;
  final VoidCallback? onStar;
  final bool starred;
  final VoidCallback? onEdit;
  final VoidCallback? onShare;
  final VoidCallback? onOriginTap;
  final VoidCallback? onMore;

  void _openInspector(BuildContext context) {
    final first = work.mediaItems.firstOrNull;
    final takenAt = work.data['postedAt'];
    final hasDimensions = (first?.width ?? 0) > 0 && (first?.height ?? 0) > 0;
    final duration = formatMediaDuration(first?.durationMs);
    final tokens = WowDesignTokens.of(context);

    showWowFormSheet<void>(
      context: context,
      builder: (sheetContext) => WowFormSheet(
        title: ht('hPhotoInspectorTitle'),
        body: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(
            WowDesignTokens.space16,
            WowDesignTokens.space4,
            WowDesignTokens.space16,
            WowDesignTokens.space24 + MediaQuery.paddingOf(sheetContext).bottom,
          ),
          children: [
            if (work.title.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: WowDesignTokens.space12),
                child: Text(
                  work.title,
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
              ),
            Material(
              color: tokens.surface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
                side: BorderSide(color: tokens.border, width: 0.5),
              ),
              child: Column(
                children: [
                  if (takenAt != null)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.calendar_today_outlined),
                      title: Text(ht('hPhotoInspectorTakenAt')),
                      subtitle: Text(HostStrings.dateValue(takenAt)),
                    ),
                  if (hasDimensions)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.aspect_ratio_outlined),
                      title: Text(ht('hPhotoInspectorResolution')),
                      subtitle: Text('${first!.width} × ${first.height}'),
                    ),
                  if (first?.mimeType != null)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.description_outlined),
                      title: Text(ht('hPhotoInspectorFormat')),
                      subtitle: Text(first!.mimeType!),
                    ),
                  if (duration.isNotEmpty)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.schedule_outlined),
                      title: Text(ht('hPhotoInspectorDuration')),
                      subtitle: Text(duration),
                    ),
                  if (onOriginTap != null)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.link_rounded),
                      title: Text(ht('hPhotoInspectorOrigin')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        onOriginTap!();
                      },
                    ),
                ],
              ),
            ),
            if (information.isNotEmpty) ...[
              const SizedBox(height: WowDesignTokens.space16),
              ...information,
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) < -320) {
          _openInspector(context);
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 112),
                child: media,
              ),
            ),
          ),
          Positioned(
            left: WowDesignTokens.space16,
            right: WowDesignTokens.space16,
            bottom:
                WowDesignTokens.space16 + MediaQuery.paddingOf(context).bottom,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: WowGlassSurface(
                  key: const Key('photo-inspector-bar'),
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.pillRadius,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: WowDesignTokens.space12,
                    vertical: WowDesignTokens.space4,
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        if (onShare != null)
                          IconButton(
                            tooltip: ht('hShareWork205'),
                            icon: const Icon(Icons.ios_share_outlined),
                            onPressed: onShare,
                          ),
                        if (onStar != null)
                          IconButton(
                            tooltip: starred ? ht('hUnstar398') : ht('hStar68'),
                            isSelected: starred,
                            color: starred ? tokens.accent : null,
                            icon: Icon(
                              starred ? Icons.star_rounded : Icons.star_outline,
                            ),
                            onPressed: onStar,
                          ),
                        if (onEdit != null)
                          IconButton(
                            tooltip: ht('hEditImage'),
                            icon: const Icon(Icons.tune_outlined),
                            onPressed: onEdit,
                          ),
                        IconButton(
                          key: const Key('photo-inspector-info'),
                          tooltip: ht('hPhotoInspectorTitle'),
                          icon: const Icon(Icons.info_outline),
                          onPressed: () => _openInspector(context),
                        ),
                        if (onMore != null)
                          IconButton(
                            tooltip: ht('hActionMore'),
                            icon: const Icon(Icons.more_horiz),
                            onPressed: onMore,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
