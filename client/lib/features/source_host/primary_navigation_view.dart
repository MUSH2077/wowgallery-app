import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

/// Hosts finite root slots in a calm crossfade [Stack] with a constant widget
/// tree shape and per-slot [RepaintBoundary] layers. Opacity ticks flow
/// directly to `RenderAnimatedOpacity` without rebuilding subtrees per frame.
class PrimaryNavigationViewport extends StatefulWidget {
  const PrimaryNavigationViewport({
    required this.controller,
    required this.children,
    required this.physics,
    super.key,
  });
  final TabController controller;
  final List<Widget> children;
  final ScrollPhysics physics;

  @override
  State<PrimaryNavigationViewport> createState() =>
      _PrimaryNavigationViewportState();
}

class _PrimaryNavigationViewportState extends State<PrimaryNavigationViewport> {
  late bool _changing;
  late int _prev;
  late int _curr;

  @override
  void initState() {
    super.initState();
    _syncSnapshot();
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(PrimaryNavigationViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _syncSnapshot();
    }
  }

  void _syncSnapshot() {
    final maxIdx = widget.children.isEmpty ? 0 : widget.children.length - 1;
    final instant = widget.controller.animationDuration == Duration.zero;
    _changing = !instant && widget.controller.indexIsChanging;
    _prev = widget.controller.previousIndex.clamp(0, maxIdx);
    _curr = widget.controller.index.clamp(0, maxIdx);
  }

  void _handleControllerChanged() {
    final maxIdx = widget.children.isEmpty ? 0 : widget.children.length - 1;
    final instant = widget.controller.animationDuration == Duration.zero;
    final nextChanging = !instant && widget.controller.indexIsChanging;
    final nextPrev = widget.controller.previousIndex.clamp(0, maxIdx);
    final nextCurr = widget.controller.index.clamp(0, maxIdx);
    if (nextChanging != _changing || nextPrev != _prev || nextCurr != _curr) {
      setState(() {
        _changing = nextChanging;
        _prev = nextPrev;
        _curr = nextCurr;
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parentAnimation = widget.controller.animation;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          Semantics(
            key: ValueKey(i),
            role: SemanticsRole.tabPanel,
            child: Offstage(
              offstage: _changing ? (i != _prev && i != _curr) : i != _curr,
              child: FadeTransition(
                opacity: parentAnimation == null
                    ? (i == _curr
                          ? kAlwaysCompleteAnimation
                          : kAlwaysDismissedAnimation)
                    : _TabSlotOpacityAnimation(
                        parent: parentAnimation,
                        controller: widget.controller,
                        slotIndex: i,
                      ),
                child: RepaintBoundary(child: widget.children[i]),
              ),
            ),
          ),
      ],
    );
  }
}

class _TabSlotOpacityAnimation extends Animation<double>
    with AnimationWithParentMixin<double> {
  _TabSlotOpacityAnimation({
    required this.parent,
    required this.controller,
    required this.slotIndex,
  });

  @override
  final Animation<double> parent;
  final TabController controller;
  final int slotIndex;

  @override
  double get value {
    final instant = controller.animationDuration == Duration.zero;
    final changing = !instant && controller.indexIsChanging;
    final maxIdx = controller.length > 0 ? controller.length - 1 : 0;
    final prev = controller.previousIndex.clamp(0, maxIdx);
    final curr = controller.index.clamp(0, maxIdx);
    if (!changing || prev == curr) {
      return slotIndex == curr ? 1.0 : 0.0;
    }
    final t = ((parent.value - prev) / (curr - prev)).clamp(0.0, 1.0);
    if (slotIndex == curr) return Curves.easeOut.transform(t);
    if (slotIndex == prev) return (1.0 - t).clamp(0.0, 1.0);
    return 0.0;
  }
}
