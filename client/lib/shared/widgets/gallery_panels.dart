import 'motion/wow_motion.dart';
import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';

/// Push on the presenting player's navigator. A backdrop tap or Back returns
/// null. Callers that own pending reads can retire this route on invalidation.
RawDialogRoute<T> galleryPlayerPanel<T>(
  BuildContext context,
  WidgetBuilder builder,
) => RawDialogRoute<T>(
  barrierDismissible: true,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: Colors.black38,
  transitionDuration: MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : WowDesignTokens.standardMotion,
  transitionBuilder: (_, animation, _, child) => SlideTransition(
    position: animation.drive(
      Tween(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).chain(CurveTween(curve: WowDesignTokens.standardEasing)),
    ),
    child: child,
  ),
  pageBuilder: (context, _, _) => Stack(
    children: [
      Positioned.fill(
        child: GestureDetector(
          key: const ValueKey('player-panel-backdrop'),
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).maybePop(),
          child: const SizedBox.expand(),
        ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) > 320) {
              Navigator.of(context).maybePop();
            }
          },
          child: SizedBox(
            width: (MediaQuery.sizeOf(context).width * .82)
                .clamp(0, 380)
                .toDouble(),
            height: double.infinity,
            child: Theme(
              data: ThemeData.dark(),
              child: Material(
                color: const Color(0xF216181D),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(20),
                  ),
                  side: BorderSide(color: Colors.white12),
                ),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  child: Stack(
                    children: [
                      Builder(builder: builder),
                      Positioned(
                        left: 6,
                        top: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: Container(
                              width: 3.5,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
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
);

/// The same outlined surface for browse cards and gallery panels.
class GalleryPanel extends StatelessWidget {
  const GalleryPanel({
    this.radius = WowDesignTokens.sheetRadius,
    required this.child,
    this.backgroundColor,
    this.borderColor,
    this.animateColorDuration,
    this.onTap,
    this.onLongPress,
    super.key,
  });

  final double radius;
  final Widget child;
  final Color? backgroundColor;
  final Color? borderColor;
  final Duration? animateColorDuration;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final fill = backgroundColor ?? tokens.surface;
    final stroke = borderColor ?? tokens.border;
    final body = onTap == null && onLongPress == null
        ? child
        : WowSpringPress(onTap: onTap, onLongPress: onLongPress, child: child);
    final shape = RoundedRectangleBorder(
      side: BorderSide(color: stroke),
      borderRadius: BorderRadius.circular(radius),
    );
    if (animateColorDuration != null &&
        animateColorDuration! > Duration.zero &&
        !MediaQuery.disableAnimationsOf(context)) {
      return TweenAnimationBuilder<Color?>(
        duration: animateColorDuration!,
        curve: WowDesignTokens.outQuintEnter,
        tween: ColorTween(end: fill),
        builder: (_, animatedFill, _) => Material(
          color: animatedFill ?? fill,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: body,
        ),
      );
    }
    return Material(
      color: fill,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }
}

/// The header stays visible while the selected page owns its scroll position.
class GalleryDetailPanel extends StatelessWidget {
  const GalleryDetailPanel({
    required this.header,
    required this.body,
    super.key,
  });

  final Widget header, body;

  @override
  Widget build(BuildContext context) => GalleryPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const Divider(height: 1),
        Expanded(child: body),
      ],
    ),
  );
}

/// Reserve one consistent indicator for both source reads and video startup.
/// The delay avoids flashing over a cover when a response is already warm.
class GalleryProgress extends StatelessWidget {
  const GalleryProgress({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 180),
      tween: Tween(begin: 0, end: 1),
      builder: (context, progress, child) =>
          progress < 1 ? const SizedBox.shrink() : child!,
      child: const Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black54,
            shape: BoxShape.circle,
          ),
          child: Padding(
            padding: EdgeInsets.all(10),
            child: SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 3,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class GalleryCommentCard extends StatelessWidget {
  const GalleryCommentCard({
    required this.author,
    required this.avatar,
    required this.body,
    this.actions,
    this.showDivider = true,
    super.key,
  });

  final Widget author, avatar, body;
  final Widget? actions;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WowDesignTokens.space12,
            vertical: WowDesignTokens.space12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: avatar),
              const SizedBox(width: WowDesignTokens.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: author),
                        if (actions != null) actions!,
                      ],
                    ),
                    const SizedBox(height: WowDesignTokens.space4),
                    body,
                  ],
                ),
              ),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            thickness: 0.5,
            indent: 60,
            endIndent: WowDesignTokens.space12,
            color: tokens.border.withValues(alpha: 0.5),
          ),
      ],
    );
  }
}
