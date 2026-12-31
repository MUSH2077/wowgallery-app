import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import '../../shared/widgets/wow_toast.dart';
import 'primary_navigation_view.dart';
import 'gallery_video.dart' show GalleryPlaybackWindows;
import 'source_switcher.dart';

const sourcePrimarySections = [
  'browse',
  'activity',
  'personal',
  'local',
  'settings',
];

String sourcePrimaryLabel(String section) => ht(switch (section) {
  'activity' => 'hSourceActivity',
  'personal' => 'hSourcePersonal',
  'local' => 'hSourceLocal',
  'settings' => 'hSettings433',
  _ => 'hBrowse323',
});

IconData sourcePrimaryIcon(String section) => switch (section) {
  'activity' => Icons.dynamic_feed_outlined,
  'personal' => Icons.person_outline,
  'local' => Icons.photo_library_outlined,
  'settings' => Icons.settings_outlined,
  _ => Icons.explore_outlined,
};

IconData hostPrimaryIcon(int index) => switch (index) {
  1 => sourcePrimaryIcon('local'),
  2 => sourcePrimaryIcon('personal'),
  3 => Icons.download_outlined,
  4 => sourcePrimaryIcon('settings'),
  _ => sourcePrimaryIcon('browse'),
};

class PrimaryDestination {
  const PrimaryDestination({
    required this.id,
    required this.label,
    required this.icon,
    required this.builder,
    this.contentIdentity,
    this.indicator,
  });
  final Widget? indicator;
  final String id, label;
  final IconData icon;
  final WidgetBuilder builder;

  /// Changes when the root's input changes, independently of its label/activity.
  /// Without an explicit identity, a changed builder still updates the content.
  final Object? contentIdentity;
}

/// Page visibility is independent of route visibility in a retained pager.
class PrimaryPageScope extends InheritedWidget {
  const PrimaryPageScope({
    required this.id,
    required this.selected,
    required this.interactive,
    required this.onDescription,
    required super.child,
    super.key,
  });
  final String id;
  final bool selected, interactive;
  final ValueChanged<SourceDescription>? onDescription;

  static PrimaryPageScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PrimaryPageScope>();

  static bool isActive(BuildContext context) =>
      (maybeOf(context)?.selected ?? true) &&
      ModalRoute.isCurrentOf(context) != false;

  static bool canInteract(BuildContext context) =>
      (maybeOf(context)?.interactive ?? true) &&
      ModalRoute.isCurrentOf(context) != false;

  @override
  bool updateShouldNotify(PrimaryPageScope oldWidget) =>
      id != oldWidget.id ||
      selected != oldWidget.selected ||
      interactive != oldWidget.interactive;
}

/// One live pager for host and source roots. No data or image snapshots here.
class PrimaryNavigationShell extends StatefulWidget {
  const PrimaryNavigationShell({
    required this.destinations,
    required this.selected,
    required this.onSelected,
    this.onDescription,
    this.showSourceSwitch = false,
    this.instanceId,
    this.floatingNav = false,
    this.doubleBackToExit = false,
    super.key,
  });
  final List<PrimaryDestination> destinations;
  final String selected;
  final ValueChanged<String> onSelected;
  final ValueChanged<SourceDescription>? onDescription;
  final bool showSourceSwitch;
  final String? instanceId;
  final bool floatingNav;
  final bool doubleBackToExit;

  @override
  State<PrimaryNavigationShell> createState() => _PrimaryNavigationShellState();
}

class _PrimaryNavigationShellState extends State<PrimaryNavigationShell>
    with TickerProviderStateMixin {
  TabController? _tabs;
  final _opened = <String>{};
  final _activity = <String, ValueNotifier<_PageActivity>>{};
  final _slots = <ValueNotifier<PrimaryDestination>>[];
  final _pageKeys = <String, GlobalKey>{};
  final _retiredControllers = <TabController>{};
  late String _selected = widget.selected;
  bool _moving = false, _reduced = false;
  String? _outgoing;
  double _page = 0;
  bool _retargeting = false;
  DateTime? _lastBackPressedAt;

  int _index(String id) => widget.destinations
      .indexWhere((destination) => destination.id == id)
      .clamp(0, widget.destinations.length - 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_tabs == null || reduced != _reduced) {
      _reduced = reduced;
      _configure();
    }
  }

  void _configure() {
    _selected = widget.destinations[_index(_selected)].id;
    for (final slot in _slots) {
      slot.dispose();
    }
    _slots.clear();
    for (final destination in widget.destinations) {
      _slots.add(ValueNotifier(destination));
      _pageKeys.putIfAbsent(destination.id, () => GlobalKey());
    }
    _page = _index(_selected).toDouble();
    final previous = _tabs;
    if (previous != null) {
      previous.removeListener(_changed);
      _retiredControllers.add(previous);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_retiredControllers.remove(previous)) previous.dispose();
      });
    }
    _tabs = TabController(
      length: widget.destinations.length,
      initialIndex: _index(_selected),
      animationDuration: _reduced
          ? Duration.zero
          : WowDesignTokens.standardMotion,
      vsync: this,
    )..addListener(_changed);
    _opened.add(_selected);
    _moving = false;
    _syncActivity();
  }

  void _placeInSlot(String id, int slot) {
    final previous = _slots.indexWhere((value) => value.value.id == id);
    final destination = _slots[previous].value;
    _slots[previous].value = _slots[slot].value;
    _slots[slot].value = destination;
  }

  void _syncActivity() {
    for (final destination in widget.destinations) {
      final id = destination.id;
      final value = (
        opened: _opened.contains(id),
        selected: id == _selected,
        interactive: id == _selected && !_moving,
        painting: id == _selected || (_moving && id == _outgoing),
      );
      final activity = _activity[id];
      if (activity == null) {
        _activity[id] = ValueNotifier(value);
      } else {
        activity.value = value;
      }
    }
  }

  @override
  void didUpdateWidget(PrimaryNavigationShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.destinations.map((d) => d.id).join('/');
    final after = widget.destinations.map((d) => d.id).join('/');
    if (before != after) {
      _selected = widget.selected;
      _configure();
    } else if (widget.selected != oldWidget.selected &&
        widget.selected != _selected) {
      _select(widget.selected, notify: false);
    }
  }

  void _select(String id, {bool notify = true}) {
    if (_selected == id || !widget.destinations.any((d) => d.id == id)) return;
    final lower = _page.floor().clamp(0, _slots.length - 1);
    final upper = _page.ceil().clamp(0, _slots.length - 1);
    var target = _slots.indexWhere((slot) => slot.value.id == id);
    int anchor;
    if (target >= lower && target <= upper) {
      anchor = target == lower
          ? (target + 1).clamp(0, _slots.length - 1)
          : (target - 1).clamp(0, _slots.length - 1);
    } else {
      final forward = _index(id) > _index(_selected);
      final useRight = (forward && upper + 1 < _slots.length) || lower == 0;
      final adjacent = useRight ? upper + 1 : lower - 1;
      anchor = useRight ? upper : lower;
      _placeInSlot(id, adjacent);
      target = adjacent;
    }
    // Every driven transition is physically adjacent; cross-tab selection
    // moves the target into a neighbour without traversing business pages.
    _retargeting = true;
    _tabs!.index = anchor;
    setState(() {
      _outgoing = _selected;
      _selected = id;
      _opened.add(id);
      _moving = !_reduced;
      _syncActivity();
    });
    _tabs!.animateTo(target);
    _retargeting = false;
    _changed();
    if (notify) widget.onSelected(id);
  }

  void _changed() {
    if (!mounted ||
        _retargeting ||
        _tabs!.indexIsChanging ||
        (_page - _tabs!.index).abs() > .001) {
      return;
    }
    final id = _slots[_tabs!.index].value.id;
    final borrowed = _slots.asMap().entries.any(
      (e) => e.value.value.id != widget.destinations[e.key].id,
    );
    if (_moving || id != _selected || borrowed) {
      final changed = id != _selected;
      final physical = _tabs!.index;
      final logical = _index(id);
      final last = _slots.length - 1;
      setState(() {
        _selected = id;
        _opened.add(id);
        _moving = false;
        _syncActivity();
        if (borrowed) {
          // Keep the live pager at its landing position. Only restore slot
          // order when this physical edge would block a logical neighbour.
          if ((physical == 0 && logical > 0) ||
              (physical == last && logical < last)) {
            _configure();
          }
        }
      });
      if (changed) widget.onSelected(id);
    }
  }

  bool _scroll(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.horizontal) {
      return false;
    }
    _page = (notification.metrics as PageMetrics).page!;
    if (notification is ScrollEndNotification) {
      _changed();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // Slots carry live builders. Logical page keys retain state while a target
    // borrows a mounted neighbour slot in PrimaryNavigationViewport.
    for (final slot in _slots) {
      slot.value = widget.destinations.firstWhere((d) => d.id == slot.value.id);
    }
    final viewport = NotificationListener<ScrollNotification>(
      onNotification: _scroll,
      child: PrimaryNavigationViewport(
        controller: _tabs!,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (var i = 0; i < _slots.length; i++)
            ValueListenableBuilder<PrimaryDestination>(
              key: ValueKey(i),
              valueListenable: _slots[i],
              builder: (_, destination, _) => _PrimaryPane(
                key: _pageKeys[destination.id],
                activity: _activity[destination.id]!,
                destination: destination,
                onDescription: widget.onDescription,
              ),
            ),
        ],
      ),
    );

    final navItems = [
      for (final destination in widget.destinations)
        WowNavItem(
          icon: destination.icon,
          label: destination.label,
          indicator: destination.indicator,
        ),
    ];

    final scaffold = WowNavigationScaffold(
      body: Padding(
        padding: EdgeInsets.only(
          bottom: GalleryPlaybackWindows.bottomInset(context),
        ),
        child: viewport,
      ),
      items: navItems.length <= 1 ? const [] : navItems,
      selectedIndex: _index(_selected),
      onDestinationSelected: (index) => _select(widget.destinations[index].id),
      floating: widget.floatingNav,
      hideOnScroll:
          _selected != '/settings' &&
          _selected != 'settings' &&
          _selected != 'sec:settings',
      scrollScope: (_selected, widget.instanceId),
      acceptsScroll: (origin) =>
          origin?.getInheritedWidgetOfExactType<PrimaryPageScope>()?.id ==
          _selected,
    );
    final styled = AnnotatedRegion<SystemUiOverlayStyle>(
      value: wowSystemOverlayStyle(context),
      child: scaffold,
    );
    final guarded = widget.doubleBackToExit
        ? PopScope(
            canPop: Navigator.of(context).canPop(),
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              final now = DateTime.now();
              final last = _lastBackPressedAt;
              if (last != null &&
                  now.difference(last) <= const Duration(seconds: 2)) {
                _lastBackPressedAt = null;
                SystemNavigator.pop();
                return;
              }
              _lastBackPressedAt = now;
              showWowToast(
                context,
                ht('hPrivacyDoubleBackExitToast'),
                duration: const Duration(seconds: 2),
              );
            },
            child: styled,
          )
        : styled;
    return widget.showSourceSwitch
        ? SourceSwitchOverlay(instanceId: widget.instanceId, child: guarded)
        : guarded;
  }

  @override
  void dispose() {
    _tabs?.removeListener(_changed);
    _tabs?.dispose();
    for (final controller in _retiredControllers) {
      controller.dispose();
    }
    _retiredControllers.clear();
    for (final activity in _activity.values) {
      activity.dispose();
    }
    for (final slot in _slots) {
      slot.dispose();
    }
    super.dispose();
  }
}

typedef _PageActivity = ({
  bool opened,
  bool selected,
  bool interactive,
  bool painting,
});

class _PrimaryPane extends StatefulWidget {
  const _PrimaryPane({
    required this.activity,
    required this.destination,
    required this.onDescription,
    super.key,
  });
  final ValueNotifier<_PageActivity> activity;
  final PrimaryDestination destination;
  final ValueChanged<SourceDescription>? onDescription;
  @override
  State<_PrimaryPane> createState() => _PrimaryPaneState();
}

class _PrimaryPaneState extends State<_PrimaryPane>
    with AutomaticKeepAliveClientMixin {
  Widget? _content;
  Object? _contentIdentity;
  @override
  bool get wantKeepAlive => widget.activity.value.opened;
  @override
  void initState() {
    super.initState();
    widget.activity.addListener(_changed);
  }

  void _changed() {
    updateKeepAlive();
    setState(() {});
  }

  @override
  void didUpdateWidget(_PrimaryPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activity != widget.activity) {
      oldWidget.activity.removeListener(_changed);
      widget.activity.addListener(_changed);
      updateKeepAlive();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final activity = widget.activity.value;
    if (!activity.opened) return const SizedBox.expand();
    // The pane already rebuilds for activity/position changes. Track locale at
    // this boundary so reparenting does not dirty the cached content factory.
    final identity = (
      widget.destination.contentIdentity ?? widget.destination.builder,
      Localizations.maybeLocaleOf(context),
    );
    if (_content == null || _contentIdentity != identity) {
      _contentIdentity = identity;
      _content = Builder(
        builder: (context) {
          return widget.destination.builder(context);
        },
      );
    }
    return PrimaryPageScope(
      id: widget.destination.id,
      selected: activity.selected,
      interactive: activity.interactive,
      onDescription: widget.onDescription,
      child: TickerMode(
        enabled: activity.painting,
        child: ExcludeSemantics(
          excluding: !activity.selected,
          child: ExcludeFocus(
            excluding: !activity.interactive,
            child: IgnorePointer(
              ignoring: !activity.interactive,
              child: HeroMode(enabled: activity.selected, child: _content!),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.activity.removeListener(_changed);
    super.dispose();
  }
}
