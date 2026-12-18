part of 'gallery_declarative_layouts.dart';

/// A single lazy delegate for the entire timeline. A separate grid for every
/// date would mount its first work even several years outside the viewport.
class TimelineGrid extends StatefulWidget {
  const TimelineGrid({
    super.key,
    required this.works,
    required this.groupBy,
    required this.columns,
    required this.horizontalPad,
    required this.tileBuilder,
  });
  final List<SourceWork> works;
  final String groupBy;
  final int columns;
  final double horizontalPad;
  final Widget Function(SourceWork) tileBuilder;

  @override
  State<TimelineGrid> createState() => _TimelineGridState();
}

class _TimelineGridState extends State<TimelineGrid> {
  _TimelineRows? _previous;
  Object? _calendar;
  List<TimelineDateGroup> _groups = const [];
  final _prefix = <(String, String, Object?)>[];
  final _slots = <(String, int)>[];
  final _byKey = <String, TimelineDateGroup>{};
  final _dates = <Object, (String, String)>{};

  // Refreshed covers replace the work, not its position in the calendar.
  // Keep a slot for each input, including repeated IDs and noncontiguous
  // groups. Only these private buckets are mutable, never the caller's list.
  List<TimelineDateGroup> _group() {
    final now = DateTime.now();
    final calendar = (
      widget.groupBy,
      HostStrings.locale,
      now.year,
      now.month,
      now.day,
      now.timeZoneName,
      now.timeZoneOffset,
    );
    final works = widget.works;
    (String, String, Object?) stamp(SourceWork work) =>
        (work.instanceId, work.id, _timelineDateValue(work));
    final sameCalendar = _calendar == calendar;
    var extend = sameCalendar && works.length >= _prefix.length;
    for (var i = 0; extend && i < _prefix.length; i++) {
      extend = stamp(works[i]) == _prefix[i];
    }
    if (!extend) {
      _prefix.clear();
      _slots.clear();
      _byKey.clear();
      _groups = const [];
      // A corrected date or insertion may still reuse parsed timestamps.
      // Bound this index to the current history, including after filtering.
      if (!sameCalendar || _dates.length > works.length * 2) _dates.clear();
      _calendar = calendar;
    }
    for (var i = 0; i < _slots.length; i++) {
      final (key, index) = _slots[i];
      _byKey[key]!.works[index] = works[i];
    }
    if (works.length == _prefix.length) return _groups;

    final added = works.sublist(_prefix.length);
    _prefix.addAll(added.map(stamp));
    final delta = _groupWorksForTimeline(
      added,
      groupBy: widget.groupBy,
      now: now,
      dates: _dates,
      assigned: (key, index) =>
          _slots.add((key, (_byKey[key]?.works.length ?? 0) + index)),
    );
    for (final group in delta) {
      final prior = _byKey[group.key];
      _byKey[group.key] = prior == null
          ? group
          : TimelineDateGroup(
              key: group.key,
              label: prior.label,
              works: [...prior.works, ...group.works],
            );
    }
    return _groups = _byKey.values.toList(growable: false);
  }

  final _visible = ValueNotifier<(int, int)>((-1, -1));
  (int, int)? _pending;
  @override
  void dispose() {
    _visible.dispose();
    super.dispose();
  }

  void _updateWindow((int, int) range) {
    if (_pending == null && _visible.value == range) return;
    if (_pending == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _visible.value = _pending!;
        _pending = null;
      });
    }
    _pending = range;
  }

  static const _gap = WowDesignTokens.space2;

  @override
  Widget build(BuildContext context) {
    final groups = _group();
    if (groups.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final tokens = WowDesignTokens.of(context);
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final hasTitle = groups.first.label.isNotEmpty;
    final painter = TextPainter(
      text: TextSpan(text: '00月00日', style: text.titleMedium),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout();
    final header = hasTitle
        ? painter.height.ceilToDouble() +
              WowDesignTokens.space12 +
              WowDesignTokens.space8
        : 0.0;
    painter.dispose();
    Widget title(TimelineDateGroup group) => SizedBox(
      height: header,
      child: ColoredBox(
        color: tokens.canvas.withValues(alpha: 0.92),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space16,
            WowDesignTokens.space12,
            WowDesignTokens.space16,
            WowDesignTokens.space8,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  group.label,
                  style: text.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                HostStrings.number(group.works.length),
                style: text.labelSmall?.copyWith(color: tokens.muted),
              ),
            ],
          ),
        ),
      ),
    );

    _TimelineRows? geometry;
    Widget? grid;
    double? restore;
    int? pinned;
    Widget? pinnedLabel;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        if (geometry?.width != width) {
          final old = _previous;
          final next =
              old != null &&
                  old.width == width &&
                  old.columns == widget.columns &&
                  old.pad == widget.horizontalPad &&
                  old.header == header &&
                  identical(old.groups, groups)
              ? old
              : _TimelineRows(
                  groups,
                  widget.columns,
                  width,
                  widget.horizontalPad,
                  header,
                );
          geometry = _previous = next;
          grid = null;
          pinned = null;
          restore = null;
          // A column change may also turn days into months. Anchor by work,
          // not by the row number or the old date's index.
          if (old != null &&
              constraints.scrollOffset > 0 &&
              (old.width != width ||
                  old.columns != next.columns ||
                  old.header != header ||
                  old.pad != next.pad ||
                  !identical(old.groups, groups))) {
            restore = next.restoreFrom(old, constraints.scrollOffset);
          }
        }
        final rows = geometry!;
        final offset = constraints.scrollOffset;
        final section = rows.sectionAt(offset);
        // Cache rows still participate in layout but should not animate.
        // The first row starts immediately below the pinned title.
        _updateWindow(
          constraints.remainingPaintExtent <= header
              ? (-1, -1)
              : (
                  rows.getMinChildIndexForScrollOffset(offset),
                  rows.getMaxChildIndexForScrollOffset(
                    offset + constraints.remainingPaintExtent - header,
                  ),
                ),
        );
        if (pinned != section) {
          pinned = section;
          pinnedLabel = hasTitle ? title(groups[section]) : null;
        }
        final push = section + 1 < groups.length
            ? (rows.starts[section + 1] - offset - header).clamp(-header, 0.0)
            : 0.0;
        // Keep the delegate stable while scrolling. Only the pinned label
        // moves when the next section reaches the top.
        grid ??= SliverGrid(
          key: const ValueKey('timeline-body'),
          gridDelegate: _TimelineDelegate(rows),
          delegate: SliverChildBuilderDelegate((context, i) {
            final row = rows.entries[i];
            final group = groups[row.section];
            if (row.first < 0) {
              return KeyedSubtree(
                key: ValueKey('timeline-group:${group.key}'),
                child: title(group),
              );
            }
            return ValueListenableBuilder<(int, int)>(
              valueListenable: _visible,
              builder: (context, value, child) {
                final range = _pending ?? value;
                return TickerMode(
                  enabled: i >= range.$1 && i <= range.$2,
                  child: child!,
                );
              },
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  widget.horizontalPad,
                  _gap,
                  widget.horizontalPad,
                  row.first + rows.columns >= group.works.length ? _gap : 0,
                ),
                child: Row(
                  children: [
                    for (var c = 0; c < rows.columns; c++) ...[
                      if (c > 0) const SizedBox(width: _gap),
                      Expanded(
                        child: row.first + c < group.works.length
                            ? widget.tileBuilder(group.works[row.first + c])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }, childCount: rows.entries.length),
        );
        return SliverMainAxisGroup(
          slivers: [
            if (restore != null) GalleryScrollRestore(restore!),
            if (hasTitle)
              PinnedHeaderSliver(
                child: ClipRect(
                  child: Transform.translate(
                    offset: Offset(0, push),
                    child: ExcludeSemantics(
                      excluding: section > 0,
                      child: pinnedLabel,
                    ),
                  ),
                ),
              ),
            grid!,
          ],
        );
      },
    );
  }
}

class _TimelineDelegate extends SliverGridDelegate {
  const _TimelineDelegate(this.rows);
  final _TimelineRows rows;
  @override
  SliverGridLayout getLayout(SliverConstraints constraints) => rows;
  @override
  bool shouldRelayout(_TimelineDelegate oldDelegate) =>
      oldDelegate.rows != rows;
}

/// Exact offsets keep a jump to distant history independent of the number
/// of preceding dates. The first title occupies the pinned sliver itself.
class _TimelineRows extends SliverGridLayout {
  _TimelineRows(this.groups, this.columns, this.width, this.pad, this.header) {
    const gap = WowDesignTokens.space2;
    final side = ((width - 2 * pad - (columns - 1) * gap) / columns).clamp(
      0.0,
      double.infinity,
    );
    for (var s = 0; s < groups.length; s++) {
      starts.add(s == 0 ? 0 : height + header);
      if (s > 0 && header > 0) _add(s, -1, header);
      final count = groups[s].works.length;
      for (var i = 0; i < count; i += columns) {
        _add(s, i, side + gap + (i + columns >= count ? gap : 0));
      }
    }
  }

  final List<TimelineDateGroup> groups;
  final int columns;
  final double width, header;
  final starts = <double>[];
  final entries = <({int section, int first, double top, double extent})>[];
  final double pad;
  double get height =>
      entries.isEmpty ? 0 : entries.last.top + entries.last.extent;

  void _add(int section, int first, double extent) {
    entries.add((section: section, first: first, top: height, extent: extent));
  }

  static int _floor(int count, double offset, double Function(int) at) {
    var low = 0, high = count;
    while (low + 1 < high) {
      final mid = (low + high) ~/ 2;
      if (at(mid) <= offset) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return low;
  }

  int sectionAt(double offset) =>
      _floor(starts.length, offset, (i) => starts[i]);

  double? restoreFrom(_TimelineRows old, double offset) {
    var first = old.getMinChildIndexForScrollOffset(offset);
    if (old.entries[first].first < 0) first++;
    final row = old.entries[first];
    final previous = old.groups[row.section].works[row.first];
    if (first < entries.length) {
      final same = entries[first];
      if (same.first >= 0 && same.top == row.top && same.extent == row.extent) {
        final item = groups[same.section].works[same.first];
        if (item.instanceId == previous.instanceId && item.id == previous.id) {
          return null;
        }
      }
    }
    final positions = <(String, String), int>{};
    for (var i = 0; i < entries.length; i++) {
      final target = entries[i];
      if (target.first < 0) continue;
      final items = groups[target.section].works;
      for (
        var j = target.first;
        j < target.first + columns && j < items.length;
        j++
      ) {
        positions[(items[j].instanceId, items[j].id)] = i;
      }
    }
    int? index = positions[(previous.instanceId, previous.id)];
    // After a removal prefer a surviving work in this row or the next
    // visible rows. A completely new selection keeps its own scroll policy.
    for (var d = 0; index == null && d < old.entries.length; d++) {
      for (final i in [first + d, if (d != 0) first - d]) {
        if (i < 0 || i >= old.entries.length) continue;
        final neighbor = old.entries[i];
        if (neighbor.first < 0) continue;
        for (final work
            in old.groups[neighbor.section].works
                .skip(neighbor.first)
                .take(old.columns)) {
          index = positions[(work.instanceId, work.id)];
          if (index != null) break;
        }
        if (index != null) break;
      }
    }
    if (index == null) return null;
    final target = entries[index];
    final delta = (offset - row.top).clamp(-header, target.extent - 1);
    final desired = (target.top + delta).clamp(0.0, height);
    return (desired - offset).abs() > 0.5 ? desired : null;
  }

  @override
  double computeMaxScrollOffset(int childCount) => height;
  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) =>
      _floor(entries.length, scrollOffset, (i) => entries[i].top);
  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      getMinChildIndexForScrollOffset(scrollOffset);
  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    final row = entries[index];
    return SliverGridGeometry(
      scrollOffset: row.top,
      crossAxisOffset: 0,
      mainAxisExtent: row.extent,
      crossAxisExtent: width,
    );
  }
}
