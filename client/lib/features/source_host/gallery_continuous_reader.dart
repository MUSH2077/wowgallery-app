import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'dart:math' as math;
import 'package:photo_view/photo_view.dart';
import 'gallery_reader_layout.dart';

class ReaderAnchor {
  const ReaderAnchor(this.index, [this.fraction = 0]);
  final int index;
  final double fraction;
}

/// PhotoView's original/covering cycle can collapse to the minimum scale for
/// height-fitted wide images. Keep pinch/pan in PhotoView and explicitly toggle
/// between the selected fit and twice that scale for continuous pages.
class GalleryContinuousImage extends StatefulWidget {
  const GalleryContinuousImage({
    required this.image,
    required this.initialScale,
    required this.background,
    required this.doubleTap,
    required this.onTap,
    this.doubleTapScale = 2.0,
    this.loadingPlaceholder,
    this.errorBuilder,
    super.key,
  });
  final ImageProvider image;
  final double initialScale;
  final double doubleTapScale;
  final Color background;
  final bool doubleTap;
  final VoidCallback onTap;
  final Widget? loadingPlaceholder;
  final ImageErrorWidgetBuilder? errorBuilder;
  @override
  State<GalleryContinuousImage> createState() => _GalleryContinuousImageState();
}

class _GalleryContinuousImageState extends State<GalleryContinuousImage> {
  final _controller = PhotoViewController();
  @override
  void didUpdateWidget(GalleryContinuousImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialScale != widget.initialScale) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _controller.scale = widget.initialScale;
          _controller.position = Offset.zero;
        }
      });
    }
  }

  PhotoViewScaleState _cycle(PhotoViewScaleState state) {
    if (widget.doubleTap) {
      final enlarged =
          (_controller.scale ?? widget.initialScale) >
          widget.initialScale * 1.01;
      _controller.scale =
          widget.initialScale * (enlarged ? 1 : widget.doubleTapScale);
      if (enlarged) _controller.position = Offset.zero;
    }
    return state;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhotoView(
    controller: _controller,
    imageProvider: widget.image,
    gaplessPlayback: true,
    loadingBuilder: widget.loadingPlaceholder == null
        ? (_, __) => ColoredBox(color: widget.background)
        : (_, __) => widget.loadingPlaceholder!,
    errorBuilder: widget.errorBuilder,
    backgroundDecoration: BoxDecoration(color: widget.background),
    initialScale: widget.initialScale,
    minScale: widget.initialScale,
    maxScale: widget.initialScale * 4,
    scaleStateCycle: _cycle,
    onTapUp: (_, __, ___) => widget.onTap(),
  );
}

/// Exact extents let long works jump without constructing the preceding pages.
class ReaderGeometry {
  ReaderGeometry(List<Size?> sizes, this.viewport, String fit, {this.gap = 0})
    : assert(gap >= 0) {
    offsets.add(0);
    for (final candidate in sizes) {
      final size =
          candidate != null &&
              candidate.width.isFinite &&
              candidate.height.isFinite &&
              candidate.width > 0 &&
              candidate.height > 0
          ? candidate
          : viewport;
      final height = (size.height * readerImageScale(size, viewport, fit))
          .clamp(1.0, 10000000.0);
      heights.add(height);
      // Progress is relative to the image, never to the optional gutter.
      offsets.add(
        offsets.last + height + gapAfter(heights.length - 1, sizes.length),
      );
    }
  }
  final Size viewport;
  final double gap;
  double gapAfter(int index, int count) => index + 1 == count ? 0 : gap;
  final heights = <double>[], offsets = <double>[];
  int indexAt(double offset) {
    var low = 0, high = heights.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (offsets[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  ReaderAnchor anchorAt(double offset) {
    final index = indexAt(offset);
    return ReaderAnchor(
      index,
      ((offset - offsets[index]) / heights[index]).clamp(0, 1),
    );
  }

  double offsetFor(ReaderAnchor anchor) {
    final index = anchor.index.clamp(0, heights.length - 1);
    return offsets[index] + heights[index] * anchor.fraction.clamp(0, 1);
  }

  Set<int> visible(double offset, double extent) => {
    for (
      var index = indexAt(offset);
      index <= indexAt(offset + extent - .01);
      index++
    )
      index,
  };
}

class ContinuousReaderController extends ChangeNotifier {
  ReaderAnchor anchor = const ReaderAnchor(0);
  void jump(ReaderAnchor value) {
    anchor = value;
    notifyListeners();
  }
}

class GalleryContinuousReader extends StatefulWidget {
  const GalleryContinuousReader({
    required this.sizes,
    this.gap = 0,
    required this.fit,
    this.preload = false,
    required this.controller,
    required this.pageBuilder,
    required this.onVisible,
    required this.onAnchor,
    super.key,
  });
  final List<Size?> sizes;
  final double gap;
  final String fit;
  final bool preload;
  final ContinuousReaderController controller;
  final Widget Function(BuildContext, int, Size, Size) pageBuilder;
  final ValueChanged<Set<int>> onVisible;
  final ValueChanged<ReaderAnchor> onAnchor;
  @override
  State<GalleryContinuousReader> createState() =>
      _GalleryContinuousReaderState();
}

class _GalleryContinuousReaderState extends State<GalleryContinuousReader> {
  final _scroll = ScrollController();
  ReaderGeometry? _geometry;
  bool _restoring = false;
  int _revision = 0;
  @override
  void initState() {
    super.initState();
    _scroll.addListener(_report);
    widget.controller.addListener(_jump);
  }

  void _jump() => _restore(widget.controller.anchor);
  void _restore(ReaderAnchor anchor) {
    _restoring = true;
    final revision = ++_revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          revision != _revision ||
          !_scroll.hasClients ||
          _geometry == null) {
        return;
      }
      _scroll.jumpTo(
        _geometry!.offsetFor(anchor).clamp(0, _scroll.position.maxScrollExtent),
      );
      _restoring = false;
      _report();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _report() {
    if (_restoring || !_scroll.hasClients || _geometry == null) return;
    final anchor = _geometry!.anchorAt(_scroll.offset);
    widget.controller.anchor = anchor;
    widget.onAnchor(anchor);
    widget.onVisible(
      _geometry!.visible(_scroll.offset, _scroll.position.viewportDimension),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_jump);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final next = ReaderGeometry(
        widget.sizes,
        constraints.biggest,
        widget.fit,
        gap: widget.gap,
      );
      final previous = _geometry;
      final anchor = widget.controller.anchor;
      if (previous == null ||
          previous.viewport != next.viewport ||
          previous.gap != next.gap ||
          previous.heights.length != next.heights.length ||
          (next.offsetFor(anchor) - previous.offsetFor(anchor)).abs() > 0.5) {
        _geometry = next;
        _restore(anchor);
      } else {
        _geometry = next;
      }
      return PhotoViewGestureDetectorScope(
        axis: Axis.vertical,
        child: ListView.builder(
          key: const ValueKey('continuousReaderList'),
          controller: _scroll,
          scrollCacheExtent: widget.preload
              ? const ScrollCacheExtent.viewport(0.75)
              : const ScrollCacheExtent.pixels(0),
          padding: EdgeInsets.only(
            bottom: math.max(0, next.viewport.height - next.heights.last),
          ),
          itemCount: next.heights.length,
          itemExtentBuilder: (index, _) =>
              next.offsets[index + 1] - next.offsets[index],
          itemBuilder: (context, index) => Padding(
            padding: EdgeInsets.only(
              bottom: next.gapAfter(index, next.heights.length),
            ),
            child: widget.pageBuilder(
              context,
              index,
              Size(next.viewport.width, next.heights[index]),
              next.viewport,
            ),
          ),
        ),
      );
    },
  );
}
