import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/design_tokens.dart';
import 'wow_containers.dart';

/// Semantic tone for a lightweight top-floating [WowToast].
enum WowToastTone { neutral, success, warning, error }

/// Compact top-floating glass capsule notification that replaces Material's
/// bottom-anchored SnackBar across WowGallery.
class WowToast extends StatelessWidget {
  const WowToast({
    required this.message,
    this.tone = WowToastTone.neutral,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
    super.key,
  });

  final String message;
  final WowToastTone tone;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = switch (tone) {
      WowToastTone.neutral => tokens.accent,
      WowToastTone.success => tokens.success,
      WowToastTone.warning => tokens.warning,
      WowToastTone.error => tokens.danger,
    };
    final leadingIcon =
        icon ??
        switch (tone) {
          WowToastTone.neutral => null,
          WowToastTone.success => Icons.check_circle_outline_rounded,
          WowToastTone.warning => Icons.warning_amber_rounded,
          WowToastTone.error => Icons.error_outline_rounded,
        };
    final background = dark ? const Color(0xE8171B22) : const Color(0xF21B2028);
    final foreground = const Color(0xFFF3F4F6);
    final border = tone == WowToastTone.neutral
        ? const Color(0x2EFFFFFF)
        : accent.withValues(alpha: 0.45);
    final hasAction = actionLabel != null && onAction != null;
    final radius = BorderRadius.circular(
      hasAction ? WowDesignTokens.cardRadius : WowDesignTokens.pillRadius,
    );

    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: const [
            BoxShadow(
              color: Color(0x38000000),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: WowGlassSurface(
          borderRadius: radius,
          backgroundColor: background,
          borderColor: border,
          padding: EdgeInsets.symmetric(
            horizontal: hasAction
                ? WowDesignTokens.space12
                : WowDesignTokens.space16,
            vertical: WowDesignTokens.space8 + 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, size: 18, color: accent),
                const SizedBox(width: WowDesignTokens.space8),
              ],
              Flexible(
                child: Text(
                  message,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: foreground,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              if (hasAction) ...[
                const SizedBox(width: WowDesignTokens.space8),
                WowToastAction(
                  label: actionLabel!,
                  color: dark ? tokens.accent : const Color(0xFF93C5FD),
                  onPressed: () {
                    onDismiss?.call();
                    onAction?.call();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (onDismiss == null) return content;
    return Dismissible(
      key: ValueKey('wow-toast-$message-$actionLabel'),
      direction: DismissDirection.up,
      onDismissed: (_) => onDismiss?.call(),
      child: content,
    );
  }
}

/// Interactive action chip rendered inside a [WowToast].
class WowToastAction extends StatelessWidget {
  const WowToastAction({
    required this.label,
    required this.color,
    required this.onPressed,
    super.key,
  });

  final String label;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _WowToastHost {
  static OverlayEntry? _entry;
  static OverlayState? _overlay;
  static WeakReference<BuildContext>? _owner;

  static void show(
    BuildContext context,
    String message, {
    WowToastTone tone = WowToastTone.neutral,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
    IconData? icon,
  }) {
    final trimmed = message.trim();
    if (trimmed.isEmpty || !context.mounted) return;
    final overlay =
        Overlay.maybeOf(context, rootOverlay: true) ?? Overlay.maybeOf(context);
    if (overlay == null) return;

    removeImmediately();

    final effectiveDuration =
        duration ?? Duration(milliseconds: actionLabel != null ? 3800 : 2200);
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) => _AnimatedWowToastOverlay(
        message: trimmed,
        tone: tone,
        icon: icon,
        actionLabel: actionLabel,
        onAction: onAction,
        duration: effectiveDuration,
        onFinished: () {
          if (identical(_entry, entry)) {
            removeImmediately();
          }
        },
      ),
    );
    _entry = entry;
    _overlay = overlay;
    _owner = WeakReference(context);
    overlay.insert(entry);
  }

  static void removeImmediately({BuildContext? owner}) {
    if (owner != null && !identical(_owner?.target, owner)) return;
    _owner = null;
    final entry = _entry;
    final overlay = _overlay;
    _entry = null;
    _overlay = null;
    // Newly inserted entries may not have built yet. A second notification
    // in the same frame must also remove the first entry from the overlay.
    if (entry != null && overlay != null && overlay.mounted) {
      entry.remove();
      entry.dispose();
    }
  }
}

class _AnimatedWowToastOverlay extends StatefulWidget {
  const _AnimatedWowToastOverlay({
    required this.message,
    required this.tone,
    required this.duration,
    required this.onFinished,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final WowToastTone tone;
  final Duration duration;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onFinished;

  @override
  State<_AnimatedWowToastOverlay> createState() =>
      _AnimatedWowToastOverlayState();
}

class _AnimatedWowToastOverlayState extends State<_AnimatedWowToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: WowDesignTokens.fastMotion,
    reverseDuration: const Duration(milliseconds: 120),
  );
  Timer? _timer;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, _dismiss);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1;
      } else {
        unawaited(_controller.forward());
      }
    });
  }

  void _dismiss() {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    _timer?.cancel();
    _timer = null;
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onFinished();
      return;
    }
    unawaited(() async {
      try {
        await _controller.reverse().orCancel;
      } on TickerCanceled {
        // Dismissed early.
      }
      if (mounted) widget.onFinished();
    }());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    // Float below the toolbar while typing, without moving the scroll view.
    final typing =
        MediaQuery.viewInsetsOf(context).bottom > 0 &&
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null;

    final reduced = MediaQuery.disableAnimationsOf(context);
    final curved = CurvedAnimation(
      parent: _controller,
      curve: WowDesignTokens.emphasizedDecelerate,
      reverseCurve: Curves.easeIn,
    );
    return Positioned(
      top: topInset + WowDesignTokens.space12 + (typing ? kToolbarHeight : 0),
      left: WowDesignTokens.space16,
      right: WowDesignTokens.space16,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: Semantics(
            liveRegion: true,
            child: reduced
                ? WowToast(
                    message: widget.message,
                    tone: widget.tone,
                    icon: widget.icon,
                    actionLabel: widget.actionLabel,
                    onAction: widget.onAction,
                    onDismiss: widget.onFinished,
                  )
                : AnimatedBuilder(
                    animation: curved,
                    child: WowToast(
                      message: widget.message,
                      tone: widget.tone,
                      icon: widget.icon,
                      actionLabel: widget.actionLabel,
                      onAction: widget.onAction,
                      onDismiss: widget.onFinished,
                    ),
                    builder: (_, child) => Opacity(
                      opacity: curved.value,
                      child: Transform.translate(
                        offset: Offset(0, (1 - curved.value) * -14),
                        child: child,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Shows a sleek top-floating glass capsule notification.
void showWowToast(
  BuildContext context,
  String message, {
  WowToastTone tone = WowToastTone.neutral,
  Duration? duration,
  String? actionLabel,
  VoidCallback? onAction,
  IconData? icon,
}) {
  _WowToastHost.show(
    context,
    message,
    tone: tone,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
    icon: icon,
  );
}

/// Dismisses the current [WowToast], optionally only if [owner] showed it.
/// This lets a departing screen leave a newer screen's feedback intact.
void hideWowToast({BuildContext? owner}) =>
    _WowToastHost.removeImmediately(owner: owner);
