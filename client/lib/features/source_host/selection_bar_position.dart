import 'package:flutter/material.dart';
import '../../core/design_tokens.dart';

/// The caller decides whether a hidden preview needs to stay mounted.
class SelectionBarPosition extends StatelessWidget {
  const SelectionBarPosition({
    super.key,
    required this.visible,
    required this.bottomInset,
    required this.child,
  });
  final bool visible;
  final double bottomInset;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
    left: WowDesignTokens.space12,
    right: WowDesignTokens.space12,
    bottom: 10 + MediaQuery.viewPaddingOf(context).bottom + bottomInset,
    child: IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        offset: visible ? Offset.zero : const Offset(0, 1.35),
        duration: WowDesignTokens.standardMotion,
        curve: WowDesignTokens.outQuintEnter,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: WowDesignTokens.fastMotion,
          child: child,
        ),
      ),
    ),
  );
}
