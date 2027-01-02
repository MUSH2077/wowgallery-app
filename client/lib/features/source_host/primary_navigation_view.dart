import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

/// Hosts finite root slots in a calm crossfade [Stack] without horizontal
/// sliding or bounce-back, keeping every opened slot mounted to retain state.
class PrimaryNavigationViewport extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final listenable = controller.animation ?? controller;
    return AnimatedBuilder(
      animation: listenable,
      builder: (context, _) {
        final instant = controller.animationDuration == Duration.zero;
        final changing = !instant && controller.indexIsChanging;
        final prev = controller.previousIndex.clamp(0, children.length - 1);
        final curr = controller.index.clamp(0, children.length - 1);
        final animValue = controller.animation?.value ?? curr.toDouble();
        final t = !changing || prev == curr
            ? 1.0
            : ((animValue - prev) / (curr - prev)).clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < children.length; i++)
              Semantics(
                key: ValueKey(i),
                role: SemanticsRole.tabPanel,
                child: changing && (i == prev || i == curr)
                    ? Offstage(
                        offstage: false,
                        child: Opacity(
                          opacity: i == curr
                              ? Curves.easeOut.transform(t)
                              : (1.0 - t).clamp(0.0, 1.0),
                          child: children[i],
                        ),
                      )
                    : Offstage(offstage: i != curr, child: children[i]),
              ),
          ],
        );
      },
    );
  }
}
