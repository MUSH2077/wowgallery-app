import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';

/// Restores one nested viewport after its saved pages are ready, without moving
/// NestedScrollView's shared coordinator or the other creator tabs.
class GalleryScrollRestore extends LeafRenderObjectWidget {
  const GalleryScrollRestore(this.offset, {super.key});
  final double offset;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RestoreSliver(offset);
  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RestoreSliver).offset = offset;
}

class _RestoreSliver extends RenderSliver {
  _RestoreSliver(this._offset) : _pending = _offset;
  double _offset;
  double? _pending;
  set offset(double value) {
    if (value == _offset) return;
    _offset = value;
    _pending = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final target = _pending;
    _pending = null;
    final correction = target == null ? 0.0 : target - constraints.scrollOffset;
    geometry = correction.abs() > 0.5
        ? SliverGeometry(scrollOffsetCorrection: correction)
        : SliverGeometry.zero;
  }
}
