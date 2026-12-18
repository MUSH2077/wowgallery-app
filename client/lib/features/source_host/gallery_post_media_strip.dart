import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

/// A bounded, lazy strip. Each attachment keeps its own image ratio; the first
/// image sets a stable row height rather than every swipe resizing the feed.
class GalleryPostMediaStrip extends StatefulWidget {
  const GalleryPostMediaStrip({
    required this.count,
    required this.ratios,
    required this.initialPage,
    required this.onPageChanged,
    required this.itemBuilder,
    super.key,
  });
  final int count, initialPage;
  final List<double> ratios;
  final ValueChanged<int> onPageChanged;
  final Widget Function(BuildContext, int, Size) itemBuilder;

  @override
  State<GalleryPostMediaStrip> createState() => _GalleryPostMediaStripState();
}

class _GalleryPostMediaStripState extends State<GalleryPostMediaStrip> {
  ScrollController? _scroll;
  bool _scrolling = false;
  late int _selected;
  static const _gap = 2.0;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialPage;
  }

  double _ratio(int index) {
    final value = index < widget.ratios.length ? widget.ratios[index] : 1.0;
    return value.isFinite && value > 0 ? value : 1.0;
  }

  @override
  void didUpdateWidget(covariant GalleryPostMediaStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selected = widget.initialPage;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final maximumWidth = constraints.maxWidth * .86;
      final height = math.min(
        320.0,
        math.min(
          MediaQuery.sizeOf(context).height * .5,
          math.max(120.0, maximumWidth / _ratio(0)),
        ),
      );
      double width(int index) => math.min(maximumWidth, height * _ratio(index));
      // Only loaded metadata is expanded; unknown pages use a bounded estimate.
      final known = math.min(widget.count, widget.ratios.length);
      final offsets = <double>[0];
      for (var index = 0; index < known; index++) {
        offsets.add(offsets.last + width(index) + _gap);
      }
      final unknownExtent = math.min(maximumWidth, height) + _gap;
      double offset(int index) => index <= known
          ? offsets[index]
          : offsets.last + (index - known) * unknownExtent;
      final maximumOffset = math.max(
        0.0,
        offset(widget.count) - _gap - constraints.maxWidth,
      );
      _scroll ??= ScrollController(
        // Avoid an initial out-of-range ballistic correction being mistaken
        // for a user swipe and replacing an explicitly selected middle tile.
        initialScrollOffset: offset(
          widget.initialPage,
        ).clamp(0.0, maximumOffset),
        keepScrollOffset: false,
      );
      return SizedBox(
        height: height,
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth != 0 ||
                notification.metrics.axis != Axis.horizontal) {
              return false;
            }
            if (notification is ScrollStartNotification) _scrolling = true;
            if (notification is ScrollUpdateNotification && _scrolling) {
              final pixels = notification.metrics.pixels.clamp(
                0.0,
                notification.metrics.maxScrollExtent,
              );
              var lower = 0, upper = widget.count;
              while (lower + 1 < upper) {
                final middle = (lower + upper) ~/ 2;
                if (offset(middle) <= pixels) {
                  lower = middle;
                } else {
                  upper = middle;
                }
              }
              var page = lower;
              if (pixels >= offset(page) + width(page) / 2) page++;
              if (pixels > 0 &&
                  pixels >= notification.metrics.maxScrollExtent - 1) {
                page = widget.count - 1;
              }
              page = page.clamp(0, widget.count - 1);
              if (page != _selected) {
                _selected = page;
                widget.onPageChanged(page);
              }
            }
            if (notification is ScrollEndNotification) _scrolling = false;
            return false;
          },
          child: ListView.separated(
            key: const Key('post-media-strip'),
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            itemCount: widget.count,
            separatorBuilder: (_, _) => const SizedBox(width: _gap),
            itemBuilder: (context, index) {
              final imageWidth = width(index);
              final size = Size(imageWidth, imageWidth / _ratio(index));
              return SizedBox(
                key: ValueKey('post-strip-item:$index'),
                width: imageWidth,
                child: Center(
                  child: SizedBox.fromSize(
                    size: size,
                    child: widget.itemBuilder(context, index, size),
                  ),
                ),
              );
            },
          ),
        ),
      );
    },
  );

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }
}
