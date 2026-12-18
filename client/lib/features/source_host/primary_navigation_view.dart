import 'dart:async';
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

/// Uses the same public paging primitives as TabBarView, without its private
/// warp child-list freeze. All finite root slots stay mounted for logical page
/// transfers, including a target moved offscreen after a reversed gesture.
/// Unopened business pages remain lazy inside these placeholder slots.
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
  late final PageController _pages;
  var _syncing = false;
  int? _target;
  var _commands = 0;

  int get _anchor => widget.controller.indexIsChanging
      ? widget.controller.previousIndex
      : widget.controller.index;

  @override
  void initState() {
    super.initState();
    _pages = PageController(initialPage: _anchor);
    widget.controller.addListener(_drive);
    if (widget.controller.indexIsChanging) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _drive();
      });
    }
  }

  @override
  void didUpdateWidget(PrimaryNavigationViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_drive);
      widget.controller.addListener(_drive);
      _commands++;
      _target = null;
      _syncing = true;
      if (_pages.hasClients) _pages.jumpToPage(_anchor);
      _syncing = false;
      _drive();
    }
  }

  void _drive() {
    if (_syncing || !_pages.hasClients) return;
    final controller = widget.controller;
    final target = controller.index;
    if (controller.animationDuration == Duration.zero) {
      final page = _pages.position.hasContentDimensions ? _pages.page : null;
      if (page == null || (page - target).abs() > .001) {
        _pages.jumpToPage(target);
      }
      return;
    }
    if (!controller.indexIsChanging || _target == target) return;
    _target = target;
    final command = ++_commands;
    unawaited(
      _pages
          .animateToPage(
            target,
            duration: controller.animationDuration,
            curve: Curves.ease,
          )
          .whenComplete(() {
            if (mounted && command == _commands) _target = null;
          }),
    );
  }

  bool _scroll(ScrollNotification notification) {
    if (_syncing ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.horizontal ||
        (widget.controller.indexIsChanging &&
            notification is! ScrollEndNotification)) {
      return false;
    }
    final page = (notification.metrics as PageMetrics).page;
    if (page == null) return false;
    _syncing = true;
    final controller = widget.controller;
    controller.index = page.round().clamp(0, controller.length - 1);
    if (!controller.indexIsChanging) {
      controller.offset = (page - controller.index).clamp(-1.0, 1.0);
    }
    _syncing = false;
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _scroll,
        child: PageView(
          controller: _pages,
          allowImplicitScrolling: true,
          scrollCacheExtent: ScrollCacheExtent.viewport(
            widget.children.length.toDouble(),
          ),
          physics: widget.physics,
          children: [
            for (final child in widget.children)
              Semantics(
                key: child.key,
                role: SemanticsRole.tabPanel,
                child: child,
              ),
          ],
        ),
      );

  @override
  void dispose() {
    widget.controller.removeListener(_drive);
    _pages.dispose();
    super.dispose();
  }
}
