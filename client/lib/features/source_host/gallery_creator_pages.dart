import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';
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
    super.key,
  });
  final CreatorRef creator;
  final List<Map<String, dynamic>> pages;
  final Widget header, profile;
  final List<Widget>? pageBodies;

  /// Empty when the route/app is hidden. IDs are independent of display labels.
  final ValueChanged<String>? onVisiblePageChanged;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final extent = math.max(
      44.0,
      MediaQuery.textScalerOf(context).scale(14) + 24,
    );
    final tabs = buildWowDetailTabBar(
      context,
      tabs: [
        for (final page in pages) Tab(text: '${page['label']}'),
        Tab(text: ht('hProfile674')),
      ],
    );
    return DefaultTabController(
      key: ValueKey('creator-tabs:${pages.length}'),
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
                    sliver: SliverPersistentHeader(
                      pinned: true,
                      delegate: _CreatorTabHeader(
                        tokens: WowDesignTokens.of(context),
                        extent: extent,
                        tabs: tabs,
                        disableAnimations: MediaQuery.disableAnimationsOf(
                          context,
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
    final excludedKeys = <String>{
      for (final variant in variants) ...jsonMap(variant['parameters']).keys,
    };
    final selectedIndex = selected == null
        ? 0
        : variants.indexWhere(
            (v) =>
                identical(v, selected) ||
                '${v['parameters']}' == '${selected['parameters']}',
          );
    final selectedId = '${selectedIndex < 0 ? 0 : selectedIndex}';
    return SourceBrowser(
      key: ValueKey('${widget.page['operation']}/$parameters'),
      nested: true,
      instanceId: widget.creator.instanceId,
      operation: '${widget.page['operation']}',
      parameters: parameters,
      excludedInlineFilterKeys: excludedKeys,
      header: variants.length <= 1
          ? null
          : WowSubScopeRail(
              compact: true,
              items: [
                for (var i = 0; i < variants.length; i++)
                  WowScopeItem(id: '$i', label: '${variants[i]['label']}'),
              ],
              selectedId: selectedId,
              onSelected: (id) {
                final idx = int.tryParse(id);
                if (idx != null && idx >= 0 && idx < variants.length) {
                  setState(() => _variant = variants[idx]);
                }
              },
            ),
    );
  }
}

class _CreatorTabHeader extends SliverPersistentHeaderDelegate {
  _CreatorTabHeader({
    required this.tokens,
    required this.extent,
    required this.tabs,
    required this.disableAnimations,
  });
  final WowDesignTokens tokens;
  final double extent;
  final TabBar tabs;
  final bool disableAnimations;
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
    final pinned = overlapsContent || shrinkOffset > 0;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.canvas,
        border: Border(
          bottom: BorderSide(
            color: tokens.border.withValues(alpha: pinned ? 0.5 : 0.25),
            width: 0.6,
          ),
        ),
      ),
      child: AnimatedPadding(
        duration: disableAnimations
            ? Duration.zero
            : WowDesignTokens.fastMotion,
        curve: WowDesignTokens.outQuintEnter,
        padding: EdgeInsets.symmetric(horizontal: pinned ? 64 : 12),
        child: Align(alignment: Alignment.center, child: tabs),
      ),
    );
  }

  @override
  bool shouldRebuild(_CreatorTabHeader old) =>
      old.tokens != tokens ||
      old.tabs != tabs ||
      old.extent != extent ||
      old.disableAnimations != disableAnimations;
}
