import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design_tokens.dart';
import '../../core/preferences.dart';
import 'wow_containers.dart';
import 'wow_selection_bar.dart' show workSelectionBarDepth;

/// Vertical clearance added to ambient `MediaQuery.padding.bottom` when the
/// 64dp floating glass navigation pill is active.
const double wowFloatingNavClearance = 86.0;

double wowFloatingNavBottom(MediaQueryData metrics) =>
    metrics.viewPadding.bottom + 10 - 3 / metrics.devicePixelRatio;

/// Single source of truth for system status & navigation bar overlay styling.
SystemUiOverlayStyle wowSystemOverlayStyle(BuildContext context) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
      .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: theme.scaffoldBackgroundColor,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
      );
}

/// Owns the insets and scroll visibility for host and plugin navigation.
class WowNavigationScaffold extends StatefulWidget {
  const WowNavigationScaffold({
    required this.body,
    required this.items,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.floating,
    this.hideOnScroll = true,
    this.acceptsScroll,
    this.scrollScope,
    this.appBar,
    this.floatingActionButton,
    super.key,
  });

  final Widget body;
  final List<WowNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final bool floating, hideOnScroll;
  final bool Function(BuildContext?)? acceptsScroll;
  final Object? scrollScope;
  final PreferredSizeWidget? appBar;
  final Widget? floatingActionButton;

  @override
  State<WowNavigationScaffold> createState() => _WowNavigationScaffoldState();
}

class _WowNavigationScaffoldState extends State<WowNavigationScaffold> {
  final _scrollHidden = ValueNotifier(false);
  double _travel = 0;

  @override
  void didUpdateWidget(covariant WowNavigationScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.scrollScope != widget.scrollScope ||
        oldWidget.hideOnScroll != widget.hideOnScroll) {
      _scrollHidden.value = false;
      _travel = 0;
    }
  }

  bool _scroll(ScrollNotification notification) {
    if (!widget.hideOnScroll ||
        notification.metrics.axis != Axis.vertical ||
        widget.acceptsScroll?.call(notification.context) == false ||
        ModalRoute.isCurrentOf(context) == false ||
        workSelectionBarDepth.value > 0) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _travel = 0;
    }
    // Follow the finger. Momentum, programmatic jumps and horizontal pagers
    // leave the current bar state alone.
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      final delta = notification.scrollDelta ?? 0;
      if (delta == 0) return false;
      final towardLater = notification.metrics.axisDirection == AxisDirection.up
          ? -delta
          : delta;
      if (_travel.sign != towardLater.sign) _travel = 0;
      _travel += towardLater;
      if (notification.metrics.extentBefore <= 1 || _travel <= -14) {
        _scrollHidden.value = false;
      } else if (_travel >= 14) {
        _scrollHidden.value = true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    _scrollHidden.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final metrics = MediaQuery.of(context);
    final keyboard = metrics.viewInsets.bottom > 0;
    final nestedFloating =
        context.dependOnInheritedWidgetOfExactType<_FloatingNavigation>() !=
        null;
    final aboveNavigation =
        nestedFloating || widget.items.isNotEmpty && widget.floating;
    final fab = widget.floatingActionButton == null || keyboard
        ? null
        : aboveNavigation
        ? Padding(
            padding: const EdgeInsets.only(bottom: wowFloatingNavClearance),
            child: widget.floatingActionButton,
          )
        : widget.floatingActionButton;
    if (widget.items.isEmpty) {
      return Scaffold(
        appBar: widget.appBar,
        body: widget.body,
        floatingActionButton: fab,
      );
    }
    final content = NotificationListener<ScrollNotification>(
      onNotification: _scroll,
      child: widget.body,
    );
    final navigation = metrics.viewInsets.bottom != 0
        ? null
        : ListenableBuilder(
            listenable: Listenable.merge([
              _scrollHidden,
              workSelectionBarDepth,
            ]),
            builder: (_, _) => WowNavigationBar(
              items: widget.items,
              selectedIndex: widget.selectedIndex,
              onDestinationSelected: widget.onDestinationSelected,
              floating: widget.floating,
              hidden: _scrollHidden.value || workSelectionBarDepth.value > 0,
              collapseWhenHidden: workSelectionBarDepth.value > 0,
            ),
          );
    return Scaffold(
      appBar: widget.appBar,
      floatingActionButton: fab,
      bottomNavigationBar: widget.floating ? null : navigation,
      body: widget.floating
          ? Stack(
              children: [
                Positioned.fill(
                  child: Builder(
                    builder: (inner) {
                      // Scaffold already consumed the status bar with the app bar.
                      final data = MediaQuery.of(inner);
                      if (keyboard) {
                        return _FloatingNavigation(
                          child: MediaQuery(data: data, child: content),
                        );
                      }
                      return _FloatingNavigation(
                        child: MediaQuery(
                          data: data.copyWith(
                            padding: data.padding.copyWith(
                              bottom:
                                  data.padding.bottom + wowFloatingNavClearance,
                            ),
                          ),
                          child: content,
                        ),
                      );
                    },
                  ),
                ),
                if (navigation != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: wowFloatingNavBottom(metrics),
                    child: navigation,
                  ),
              ],
            )
          : content,
    );
  }
}

class _FloatingNavigation extends InheritedWidget {
  const _FloatingNavigation({required super.child});
  @override
  bool updateShouldNotify(_FloatingNavigation oldWidget) => false;
}

class WowNavItem {
  const WowNavItem({required this.icon, required this.label, this.indicator});

  /// Optional overlay that leaves the destination's hit target unchanged.
  final Widget? indicator;

  final IconData icon;
  final String label;
}

/// Shared bottom navigation bar used by both [PrimaryNavigationShell] and
/// standalone [SourceScaffold] routes so floating glass and docked styles
/// remain pixel-identical everywhere in the app.
class WowNavigationBar extends StatelessWidget {
  const WowNavigationBar({
    required this.items,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.floating = true,
    this.hidden = false,
    this.collapseWhenHidden = true,
    super.key,
  });

  final List<WowNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final bool floating;
  final bool hidden, collapseWhenHidden;

  /// Reads the persisted floating navigation preference safely, falling back
  /// when tests mount widgets without a `sharedPreferencesProvider` override.
  static bool isFloatingEnabled(WidgetRef ref, {bool fallback = true}) {
    try {
      return ref.watch(
        localPreferencesProvider.select((prefs) => prefs.floatingNavigationBar),
      );
    } catch (_) {
      return fallback;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final nativeBar = MediaQuery.removePadding(
      context: context,
      removeTop: floating,
      removeBottom: floating,
      removeLeft: floating,
      removeRight: floating,
      child: NavigationBar(
        backgroundColor: Colors.transparent,
        elevation: floating ? 0 : null,
        height: floating ? 64 : null,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        animationDuration: reduced
            ? Duration.zero
            : WowDesignTokens.standardMotion,
        selectedIndex: selectedIndex.clamp(0, items.length - 1),
        onDestinationSelected: onDestinationSelected,
        destinations: [
          for (final item in items)
            DefaultTextStyle.merge(
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              child: NavigationDestination(
                icon: item.indicator == null
                    ? Icon(item.icon)
                    : Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(item.icon),
                          PositionedDirectional(
                            top: -3,
                            end: -5,
                            child: item.indicator!,
                          ),
                        ],
                      ),
                label: item.label,
              ),
            ),
        ],
      ),
    );
    final bar = LayoutBuilder(
      builder: (_, constraints) => Center(
        heightFactor: 1,
        child: SizedBox(
          width: constraints.maxWidth * (items.length / 5).clamp(0.0, 1.0),
          child: nativeBar,
        ),
      ),
    );
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final content = !floating
        ? ColoredBox(
            color:
                NavigationBarTheme.of(context).backgroundColor ??
                Theme.of(context).colorScheme.surfaceContainer,
            child: bar,
          )
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.pillRadius,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.22),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: WowGlassSurface(
                  // The body moves behind this persistent bar on every
                  // scroll frame. A stable raised surface avoids resampling
                  // the whole strip and changing material mid-gesture.
                  translucent: false,
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.pillRadius,
                  ),
                  child: bar,
                ),
              ),
            ),
          );
    final motion = reduced ? Duration.zero : WowDesignTokens.standardMotion;
    final animated = ExcludeSemantics(
      excluding: hidden,
      child: IgnorePointer(
        ignoring: hidden,
        child: AnimatedSlide(
          offset: hidden ? const Offset(0, 1.35) : Offset.zero,
          duration: motion,
          curve: WowDesignTokens.emphasizedDecelerate,
          child: AnimatedOpacity(
            opacity: hidden ? 0.0 : 1.0,
            duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
            child: RepaintBoundary(child: content),
          ),
        ),
      ),
    );
    if (floating) {
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: narrow ? WowDesignTokens.space8 : WowDesignTokens.space12,
        ),
        child: animated,
      );
    }
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: hidden && collapseWhenHidden ? 0.0 : 1.0,
        duration: motion,
        curve: WowDesignTokens.emphasizedDecelerate,
        child: animated,
      ),
    );
  }
}
