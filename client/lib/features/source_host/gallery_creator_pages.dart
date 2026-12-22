import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'source_browser.dart';
import 'dart:math' as math;

/// Shared creator paging; each browser owns its requests and saved conditions.
class GalleryCreatorPages extends StatelessWidget {
  const GalleryCreatorPages(
    this.creator, {
    required this.pages,
    required this.header,
    required this.profile,
    this.pageBodies,
    this.onVisiblePageChanged,
    this.collapsedLeadingInset,
    super.key,
  });
  final CreatorRef creator;
  final List<Map<String, dynamic>> pages;
  final Widget header, profile;
  final List<Widget>? pageBodies;

  /// Empty when the route/app is hidden. IDs are independent of display labels.
  final ValueChanged<String>? onVisiblePageChanged;

  /// Space for the host control while collapsed; null preserves source layout.
  final double? collapsedLeadingInset;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final extent = math.max(
      56.0,
      MediaQuery.textScalerOf(context).scale(16) + 24,
    );
    final tabs = TabBar(
      isScrollable: true,
      tabAlignment: TabAlignment.center,
      tabs: [
        for (final page in pages) Tab(text: '${page['label']}'),
        Tab(text: ht('hProfile674')),
      ],
    );
    return DefaultTabController(
      length: pages.length + 1,
      child: _CreatorPageVisibility(
        ids: [
          for (var i = 0; i < pages.length; i++)
            '${pages[i]['id'] ?? 'page/$i'}',
          'profile',
        ],
        onChanged: onVisiblePageChanged,
        child: pages.isEmpty
            ? CustomScrollView(
                key: PageStorageKey('profile/${creator.toJson()}'),
                slivers: [
                  SliverToBoxAdapter(child: header),
                  SliverToBoxAdapter(child: profile),
                ],
              )
            : NestedScrollView(
                headerSliverBuilder: (context, innerScrolled) => [
                  SliverToBoxAdapter(child: header),
                  SliverOverlapAbsorber(
                    handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                      context,
                    ),
                    sliver: SliverLayoutBuilder(
                      builder: (context, constraints) => SliverPersistentHeader(
                        pinned: true,
                        delegate: _CreatorTabHeader(
                          Theme.of(context).colorScheme.surface,
                          innerScrolled ||
                              (collapsedLeadingInset != null &&
                                  constraints.remainingPaintExtent >=
                                      constraints.viewportMainAxisExtent -
                                          extent),
                          extent,
                          collapsedLeadingInset,
                          tabs,
                        ),
                      ),
                    ),
                  ),
                ],
                body: TabBarView(
                  children: [
                    if (pageBodies != null)
                      ...pageBodies!
                    else
                      for (final page in pages)
                        _CreatorBrowser(
                          creator,
                          page,
                          key: ValueKey(
                            '${page['operation']}/${page['parameters']}',
                          ),
                        ),
                    Builder(
                      builder: (context) => CustomScrollView(
                        key: PageStorageKey('profile/${creator.toJson()}'),
                        slivers: [
                          SliverOverlapInjector(
                            handle:
                                NestedScrollView.sliverOverlapAbsorberHandleFor(
                                  context,
                                ),
                          ),
                          SliverToBoxAdapter(child: profile),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _CreatorPageVisibility extends StatefulWidget {
  const _CreatorPageVisibility({
    required this.ids,
    required this.child,
    this.onChanged,
  });
  final List<String> ids;
  final Widget child;
  final ValueChanged<String>? onChanged;
  @override
  State<_CreatorPageVisibility> createState() => _CreatorPageVisibilityState();
}

class _CreatorPageVisibilityState extends State<_CreatorPageVisibility>
    with WidgetsBindingObserver {
  TabController? _controller;
  bool _foreground = true, _routeVisible = true;
  String? _last;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = DefaultTabController.of(context);
    if (!identical(controller, _controller)) {
      _controller?.removeListener(_notify);
      _controller = controller;
      controller.addListener(_notify);
    }
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    _notify();
  }

  @override
  void didUpdateWidget(_CreatorPageVisibility old) {
    super.didUpdateWidget(old);
    _notify();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _notify();
  }

  void _notify() {
    if (widget.onChanged == null) return;
    // A background transition might be the last event before frames stop.
    // Cancel now; entering a visible page still waits until after layout.
    if (!_foreground) {
      if (_last != '') {
        _last = '';
        widget.onChanged?.call('');
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = _controller?.index ?? 0;
      final id = _foreground && _routeVisible && index < widget.ids.length
          ? widget.ids[index]
          : '';
      if (_last == id) return;
      _last = id;
      widget.onChanged?.call(id);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
  @override
  void dispose() {
    _controller?.removeListener(_notify);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class _CreatorBrowser extends StatefulWidget {
  const _CreatorBrowser(this.creator, this.page, {super.key});
  final CreatorRef creator;
  final Map<String, dynamic> page;
  @override
  State<_CreatorBrowser> createState() => _CreatorBrowserState();
}

class _CreatorBrowserState extends State<_CreatorBrowser>
    with AutomaticKeepAliveClientMixin {
  Map<String, dynamic>? _variant;
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    super.build(context);
    final variants = jsonMaps(widget.page['variants']);
    final selected = _variant ?? variants.firstOrNull;
    final parameters = {
      ...jsonMap(widget.page['parameters']),
      ...jsonMap(selected?['parameters']),
      'id': widget.creator.id,
    };
    return SourceBrowser(
      key: ValueKey('${widget.page['operation']}/$parameters'),
      nested: true,
      instanceId: widget.creator.instanceId,
      operation: '${widget.page['operation']}',
      parameters: parameters,
      header: variants.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final variant in variants)
                    ChoiceChip(
                      label: Text('${variant['label']}'),
                      selected:
                          identical(variant, selected) ||
                          '${variant['parameters']}' ==
                              '${selected?['parameters']}',
                      onSelected: (_) => setState(() => _variant = variant),
                    ),
                ],
              ),
            ),
    );
  }
}

class _CreatorTabHeader extends SliverPersistentHeaderDelegate {
  _CreatorTabHeader(
    this.color,
    this.reserveLeading,
    this.extent,
    this.collapsedLeadingInset,
    this.tabs,
  );
  final Color color;
  final bool reserveLeading;
  final double extent;
  final double? collapsedLeadingInset;
  final TabBar tabs;
  @override
  double get minExtent => extent;
  @override
  double get maxExtent => minExtent;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    HostStrings.bind(context);
    return ColoredBox(
      color: color,
      child: Padding(
        padding: EdgeInsets.only(
          left: overlapsContent || reserveLeading
              ? collapsedLeadingInset ?? 112
              : 0,
        ),
        child: Align(alignment: Alignment.center, child: tabs),
      ),
    );
  }

  @override
  bool shouldRebuild(_CreatorTabHeader old) =>
      old.color != color ||
      old.tabs != tabs ||
      old.extent != extent ||
      old.collapsedLeadingInset != collapsedLeadingInset ||
      old.reserveLeading != reserveLeading;
}
