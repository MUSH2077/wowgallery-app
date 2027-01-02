import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_tab_bar_policy.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_hierarchy_rails.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_browser.dart';

/// Deterministic ID for a creator page tab, independent of display labels.
String creatorPageTabId(Map<String, dynamic> page) {
  final explicit = page['id'];
  if (explicit is String && explicit.isNotEmpty) return explicit;
  return '${page['operation']}:${jsonEncode(jsonMap(page['parameters']))}';
}

/// Shared creator paging; owns its [TabController] directly so `NestedScrollView`
/// and `header` (including `CreatorAvatarHero`) never unmount when plugin tab
/// counts change between preview shell and settled RPC responses.
class GalleryCreatorPages extends StatefulWidget {
  const GalleryCreatorPages(
    this.creator, {
    required this.pages,
    required this.header,
    required this.profile,
    this.pageBodies,
    this.onVisiblePageChanged,
    this.tabBarStore,
    this.allowTabCustomization = true,
    super.key,
  });

  final CreatorRef creator;
  final List<Map<String, dynamic>> pages;
  final Widget header, profile;
  final List<Widget>? pageBodies;

  /// Empty when the route/app is hidden. IDs are independent of display labels.
  final ValueChanged<String>? onVisiblePageChanged;

  /// Optional declarative store persisting tab order & hidden creator tabs.
  final SourceTabBarStore? tabBarStore;

  /// Whether long-press jiggle editing, drag reordering, and hiding tabs are
  /// enabled on the creator tab strip.
  final bool allowTabCustomization;

  @override
  State<GalleryCreatorPages> createState() => _GalleryCreatorPagesState();
}

class _CreatorResolvedTab {
  const _CreatorResolvedTab({
    required this.id,
    required this.label,
    required this.isProfile,
    this.page,
    this.body,
  });

  final String id;
  final String label;
  final bool isProfile;
  final Map<String, dynamic>? page;
  final Widget? body;
}

class _GalleryCreatorPagesState extends State<GalleryCreatorPages>
    with TickerProviderStateMixin {
  late TabController _tabController;
  String? _activeTabId;
  bool _editingTabs = false;
  bool _reduced = false;
  List<_CreatorResolvedTab> _allTabs = const [];
  List<_CreatorResolvedTab> _visibleTabs = const [];
  List<_CreatorResolvedTab> _hiddenTabs = const [];

  @override
  void initState() {
    super.initState();
    widget.tabBarStore?.addListener(_onTabStoreChanged);
    _recomputeTabs();
    _tabController = TabController(
      length: math.max(1, _visibleTabs.length),
      initialIndex: _resolveInitialIndex(),
      vsync: this,
    );
    _tabController.addListener(_onTabControllerChanged);
    _activeTabId = _visibleTabs.isEmpty
        ? null
        : _visibleTabs[_tabController.index].id;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced != _reduced) {
      _reduced = reduced;
      _replaceTabController(
        length: math.max(1, _visibleTabs.length),
        initialIndex: _resolveInitialIndex(),
      );
    }
    // Re-bind labels when locale changes.
    HostStrings.bind(context);
    final prevProfileLabel = _allTabs
        .where((t) => t.isProfile)
        .firstOrNull
        ?.label;
    final nextProfileLabel = ht('hProfile674');
    if (prevProfileLabel != null && prevProfileLabel != nextProfileLabel) {
      _recomputeTabs();
    }
  }

  @override
  void didUpdateWidget(GalleryCreatorPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tabBarStore, widget.tabBarStore)) {
      oldWidget.tabBarStore?.removeListener(_onTabStoreChanged);
      widget.tabBarStore?.addListener(_onTabStoreChanged);
    }
    final prevLen = _visibleTabs.length;
    _recomputeTabs();
    final nextLen = math.max(1, _visibleTabs.length);
    if (nextLen != prevLen) {
      _replaceTabController(
        length: nextLen,
        initialIndex: _resolveInitialIndex(),
      );
    } else {
      final targetIdx = _resolveInitialIndex();
      if (_tabController.index != targetIdx) {
        _tabController.index = targetIdx;
      }
      _activeTabId = _visibleTabs.isEmpty
          ? null
          : _visibleTabs[_tabController.index].id;
    }
  }

  void _onTabStoreChanged() {
    if (!mounted) return;
    final prevLen = _visibleTabs.length;
    final prevIds = _visibleTabs.map((t) => t.id).toList(growable: false);
    setState(() {
      _recomputeTabs();
      final nextIds = _visibleTabs.map((t) => t.id).toList(growable: false);
      final nextLen = math.max(1, _visibleTabs.length);
      if (nextLen != prevLen) {
        _replaceTabController(
          length: nextLen,
          initialIndex: _resolveInitialIndex(),
        );
      } else if (!_listEquals(prevIds, nextIds)) {
        final targetIdx = _resolveInitialIndex();
        if (_tabController.index != targetIdx) {
          _tabController.index = targetIdx;
        }
      }
    });
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _onTabControllerChanged() {
    if (!mounted) return;
    final idx = _tabController.index;
    if (idx < 0 || idx >= _visibleTabs.length) return;
    final id = _visibleTabs[idx].id;
    if (id != _activeTabId) {
      setState(() => _activeTabId = id);
    }
  }

  void _replaceTabController({required int length, required int initialIndex}) {
    final safeLength = math.max(1, length);
    final safeIndex = initialIndex.clamp(0, safeLength - 1);
    final previous = _tabController;
    previous.removeListener(_onTabControllerChanged);
    final next = TabController(
      length: safeLength,
      initialIndex: safeIndex,
      animationDuration: _reduced ? Duration.zero : WowDesignTokens.fastMotion,
      vsync: this,
    );
    next.addListener(_onTabControllerChanged);
    _tabController = next;
    _activeTabId = _visibleTabs.isEmpty ? null : _visibleTabs[safeIndex].id;
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  int _resolveInitialIndex() {
    if (_visibleTabs.isEmpty) return 0;
    if (_activeTabId != null) {
      final idx = _visibleTabs.indexWhere((t) => t.id == _activeTabId);
      if (idx >= 0) return idx;
    }
    return 0;
  }

  void _recomputeTabs() {
    final profileLabel = ht('hProfile674');
    final available = <_CreatorResolvedTab>[
      for (var i = 0; i < widget.pages.length; i++)
        _CreatorResolvedTab(
          id: creatorPageTabId(widget.pages[i]),
          label: '${widget.pages[i]['label']}',
          isProfile: false,
          page: widget.pages[i],
          body: widget.pageBodies != null && i < widget.pageBodies!.length
              ? widget.pageBodies![i]
              : null,
        ),
      _CreatorResolvedTab(id: 'profile', label: profileLabel, isProfile: true),
    ];
    _allTabs = available;
    final store = widget.tabBarStore;
    if (store == null || !widget.allowTabCustomization) {
      _visibleTabs = available;
      _hiddenTabs = const [];
      return;
    }
    final layout = store.layoutFor(
      widget.creator.instanceId,
      SourceTabBarStore.creatorTabsScope,
    );
    final resolved = layout.resolve(available, (t) => t.id, minVisible: 1);
    _visibleTabs = resolved.visible;
    _hiddenTabs = resolved.hidden;
  }

  Future<void> _reorderTab(int oldIndex, int newIndex) async {
    final store = widget.tabBarStore;
    if (store == null) return;
    final visibleIds = [for (final t in _visibleTabs) t.id];
    await store.reorder(
      widget.creator.instanceId,
      SourceTabBarStore.creatorTabsScope,
      visibleIds,
      oldIndex,
      newIndex,
    );
  }

  Future<void> _removeTab(String tabId) async {
    final store = widget.tabBarStore;
    if (store == null) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final hidden = await store.hide(
      widget.creator.instanceId,
      SourceTabBarStore.creatorTabsScope,
      tabId,
      allIds: [for (final t in _allTabs) t.id],
      minVisible: 1,
    );
    if (!mounted) return;
    if (!hidden) {
      showWowToast(
        context,
        isZh ? '至少保留一个可见分页' : 'Keep at least one visible tab',
      );
      return;
    }
    showWowToast(
      context,
      isZh ? '已隐藏分页，可点击 + 恢复' : 'Tab hidden — tap + to restore',
    );
  }

  Future<void> _openTabManager(BuildContext context) async {
    final store = widget.tabBarStore;
    if (store == null) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final allIds = [for (final t in _allTabs) t.id];
    await showWowActionSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final layout = store.layoutFor(
            widget.creator.instanceId,
            SourceTabBarStore.creatorTabsScope,
          );
          final resolved = layout.resolve(_allTabs, (t) => t.id, minVisible: 1);
          final visibleIds = {for (final t in resolved.visible) t.id};
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            isZh ? '管理作者分页' : 'Manage creator tabs',
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!layout.isDefault)
                          TextButton(
                            key: const ValueKey('creator-tabs-restore-default'),
                            onPressed: () async {
                              await store.resetScope(
                                widget.creator.instanceId,
                                SourceTabBarStore.creatorTabsScope,
                              );
                              if (sheetContext.mounted) setSheetState(() {});
                            },
                            child: Text(isZh ? '恢复默认' : 'Restore'),
                          ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      children: [
                        for (final tab in _allTabs)
                          SwitchListTile(
                            key: ValueKey('creator-tab-toggle:${tab.id}'),
                            dense: true,
                            title: Text(tab.label),
                            value: visibleIds.contains(tab.id),
                            onChanged: (enabled) async {
                              if (enabled) {
                                await store.restore(
                                  widget.creator.instanceId,
                                  SourceTabBarStore.creatorTabsScope,
                                  tab.id,
                                );
                              } else {
                                final ok = await store.hide(
                                  widget.creator.instanceId,
                                  SourceTabBarStore.creatorTabsScope,
                                  tab.id,
                                  allIds: allIds,
                                  minVisible: 1,
                                );
                                if (!ok && sheetContext.mounted) {
                                  showWowToast(
                                    sheetContext,
                                    isZh
                                        ? '至少保留一个可见分页'
                                        : 'Keep at least one visible tab',
                                  );
                                }
                              }
                              if (sheetContext.mounted) setSheetState(() {});
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    widget.tabBarStore?.removeListener(_onTabStoreChanged);
    _tabController.removeListener(_onTabControllerChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final canCustomize =
        widget.allowTabCustomization && widget.tabBarStore != null;
    final selectedId = _visibleTabs.isEmpty
        ? null
        : _visibleTabs[_tabController.index.clamp(0, _visibleTabs.length - 1)]
              .id;
    final textScale = MediaQuery.textScalerOf(context).scale(14);
    final extent = math.max(
      _editingTabs ? 52.0 : 46.0,
      textScale + (_editingTabs ? 32.0 : 26.0),
    );

    final tabStrip = WowEditorialTabStrip(
      key: const ValueKey('creator-editorial-tab-strip'),
      items: [
        for (final tab in _visibleTabs)
          WowScopeItem(
            id: tab.id,
            label: tab.label,
            removable: canCustomize && _visibleTabs.length > 1,
            itemKey: ValueKey('creator-tab-item:${tab.id}'),
          ),
      ],
      selectedId: selectedId,
      onSelected: (id) {
        final idx = _visibleTabs.indexWhere((t) => t.id == id);
        if (idx >= 0 && idx != _tabController.index) {
          _tabController.animateTo(idx);
        }
      },
      editing: _editingTabs,
      onEditingChanged: canCustomize
          ? (next) {
              if (_editingTabs != next) {
                setState(() => _editingTabs = next);
              }
            }
          : null,
      onReorderItem: canCustomize
          ? (oldIdx, newIdx) => unawaited(_reorderTab(oldIdx, newIdx))
          : null,
      onRemoveItem: canCustomize
          ? (tabId) => unawaited(_removeTab(tabId))
          : null,
      onAdd: canCustomize && (_hiddenTabs.isNotEmpty || _editingTabs)
          ? () => unawaited(_openTabManager(context))
          : null,
      addButtonKey: const ValueKey('creator-tabs-add'),
      addTooltip: isZh ? '管理作者分页' : 'Manage creator tabs',
      addBadgeCount: _hiddenTabs.length,
      doneLabel: isZh ? '完成' : 'Done',
      doneButtonKey: const ValueKey('creator-tabs-done'),
      minVisibleItems: 1,
      enableStretch: false,
      padding: EdgeInsets.zero,
    );

    // ALWAYS keep NestedScrollView mounted regardless of pages.isEmpty so
    // `widget.header` and `CreatorAvatarHero` never unmount/remount or flash.
    return _CreatorPageVisibility(
      controller: _tabController,
      ids: [for (final tab in _visibleTabs) tab.id],
      onChanged: widget.onVisiblePageChanged,
      child: NestedScrollView(
        headerSliverBuilder: (context, innerScrolled) => [
          SliverToBoxAdapter(child: widget.header),
          SliverOverlapAbsorber(
            handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
            sliver: SliverPersistentHeader(
              pinned: true,
              delegate: _CreatorTabHeader(
                tokens: WowDesignTokens.of(context),
                extent: extent,
                tabStrip: tabStrip,
                disableAnimations: MediaQuery.disableAnimationsOf(context),
              ),
            ),
          ),
        ],
        body: TabBarView(
          controller: _tabController,
          children: [
            for (final tab in _visibleTabs)
              if (tab.isProfile)
                Builder(
                  key: const ValueKey('creator-tab:profile'),
                  builder: (context) => CustomScrollView(
                    key: PageStorageKey('profile/${widget.creator.toJson()}'),
                    slivers: [
                      SliverOverlapInjector(
                        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                          context,
                        ),
                      ),
                      SliverToBoxAdapter(child: widget.profile),
                    ],
                  ),
                )
              else if (tab.body != null)
                KeyedSubtree(
                  key: ValueKey('creator-tab-body:${tab.id}'),
                  child: tab.body!,
                )
              else
                _CreatorBrowser(
                  widget.creator,
                  tab.page!,
                  tabBarStore: widget.tabBarStore,
                  allowTabCustomization: widget.allowTabCustomization,
                  key: ValueKey('creator-tab:${tab.id}'),
                ),
          ],
        ),
      ),
    );
  }
}

class _CreatorPageVisibility extends StatefulWidget {
  const _CreatorPageVisibility({
    required this.controller,
    required this.ids,
    required this.child,
    this.onChanged,
  });

  final TabController controller;
  final List<String> ids;
  final Widget child;
  final ValueChanged<String>? onChanged;

  @override
  State<_CreatorPageVisibility> createState() => _CreatorPageVisibilityState();
}

class _CreatorPageVisibilityState extends State<_CreatorPageVisibility>
    with WidgetsBindingObserver {
  bool _foreground = true, _routeVisible = true;
  String? _last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    widget.controller.addListener(_notify);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    _notify();
  }

  @override
  void didUpdateWidget(_CreatorPageVisibility old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_notify);
      widget.controller.addListener(_notify);
    }
    _notify();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _notify();
  }

  void _notify() {
    if (widget.onChanged == null) return;
    if (!_foreground) {
      if (_last != '') {
        _last = '';
        widget.onChanged?.call('');
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = widget.controller.index;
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
    widget.controller.removeListener(_notify);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class _CreatorBrowser extends StatefulWidget {
  const _CreatorBrowser(
    this.creator,
    this.page, {
    this.tabBarStore,
    this.allowTabCustomization = true,
    super.key,
  });

  final CreatorRef creator;
  final Map<String, dynamic> page;
  final SourceTabBarStore? tabBarStore;
  final bool allowTabCustomization;

  @override
  State<_CreatorBrowser> createState() => _CreatorBrowserState();
}

class _CreatorBrowserState extends State<_CreatorBrowser>
    with AutomaticKeepAliveClientMixin {
  String? _selectedVariantId;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.tabBarStore?.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(_CreatorBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tabBarStore, widget.tabBarStore)) {
      oldWidget.tabBarStore?.removeListener(_onStoreChanged);
      widget.tabBarStore?.addListener(_onStoreChanged);
    }
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.tabBarStore?.removeListener(_onStoreChanged);
    super.dispose();
  }

  String _variantId(Map<String, dynamic> variant, int index) {
    final rawId = variant['id'];
    if (rawId is String && rawId.isNotEmpty) return rawId;
    final params = jsonMap(variant['parameters']);
    return params.isNotEmpty ? jsonEncode(params) : 'variant:$index';
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    super.build(context);
    final operation = '${widget.page['operation']}';
    final rawVariants = jsonMaps(widget.page['variants']);
    final indexedVariants = [
      for (var i = 0; i < rawVariants.length; i++)
        (id: _variantId(rawVariants[i], i), data: rawVariants[i]),
    ];
    final store = widget.tabBarStore;
    final scopeKey = SourceTabBarStore.creatorVariantsScope(operation);
    final canCustomize = widget.allowTabCustomization && store != null;
    final resolved = canCustomize
        ? store
              .layoutFor(widget.creator.instanceId, scopeKey)
              .resolve(indexedVariants, (v) => v.id, minVisible: 1)
        : (
            visible: indexedVariants,
            hidden: const <({String id, Map<String, dynamic> data})>[],
          );
    final visibleVariants = resolved.visible;
    final hiddenVariants = resolved.hidden;
    final activeVariant =
        visibleVariants.where((v) => v.id == _selectedVariantId).firstOrNull ??
        visibleVariants.firstOrNull;
    final parameters = {
      ...jsonMap(widget.page['parameters']),
      ...jsonMap(activeVariant?.data['parameters']),
      'id': widget.creator.id,
    };
    final excludedKeys = <String>{
      for (final variant in rawVariants) ...jsonMap(variant['parameters']).keys,
    };
    final isZh = HostStrings.locale.languageCode == 'zh';

    return SourceBrowser(
      key: ValueKey('$operation/$parameters'),
      nested: true,
      instanceId: widget.creator.instanceId,
      operation: operation,
      parameters: parameters,
      excludedInlineFilterKeys: excludedKeys,
      header: indexedVariants.length <= 1
          ? null
          : WowSubScopeRail(
              compact: true,
              items: [
                for (final v in visibleVariants)
                  WowScopeItem(
                    id: v.id,
                    label: '${v.data['label']}',
                    removable: canCustomize && visibleVariants.length > 1,
                  ),
              ],
              selectedId: activeVariant?.id,
              onSelected: (id) {
                if (id != _selectedVariantId) {
                  setState(() => _selectedVariantId = id);
                }
              },
              onReorderItem: canCustomize
                  ? (oldIdx, newIdx) => unawaited(
                      store.reorder(
                        widget.creator.instanceId,
                        scopeKey,
                        [for (final v in visibleVariants) v.id],
                        oldIdx,
                        newIdx,
                      ),
                    )
                  : null,
              onRemoveItem: canCustomize
                  ? (id) => unawaited(
                      store.hide(
                        widget.creator.instanceId,
                        scopeKey,
                        id,
                        allIds: [for (final v in indexedVariants) v.id],
                        minVisible: 1,
                      ),
                    )
                  : null,
              onAdd: canCustomize && hiddenVariants.isNotEmpty
                  ? () => unawaited(
                      showWowActionSheet<void>(
                        context: context,
                        showDragHandle: true,
                        builder: (sheetContext) => SafeArea(
                          top: false,
                          child: ListView(
                            shrinkWrap: true,
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                            children: [
                              for (final v in hiddenVariants)
                                ListTile(
                                  leading: const Icon(Icons.add_rounded),
                                  title: Text('${v.data['label']}'),
                                  onTap: () async {
                                    await store.restore(
                                      widget.creator.instanceId,
                                      scopeKey,
                                      v.id,
                                    );
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop();
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : null,
              addBadgeCount: hiddenVariants.length,
              addTooltip: isZh ? '恢复隐藏筛选' : 'Restore hidden filters',
              doneLabel: isZh ? '完成' : 'Done',
              minVisibleItems: 1,
            ),
    );
  }
}

class _CreatorTabHeader extends SliverPersistentHeaderDelegate {
  _CreatorTabHeader({
    required this.tokens,
    required this.extent,
    required this.tabStrip,
    required this.disableAnimations,
  });

  final WowDesignTokens tokens;
  final double extent;
  final Widget tabStrip;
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
        child: Align(alignment: Alignment.centerLeft, child: tabStrip),
      ),
    );
  }

  @override
  bool shouldRebuild(_CreatorTabHeader old) =>
      old.tokens != tokens ||
      old.tabStrip != tabStrip ||
      old.extent != extent ||
      old.disableAnimations != disableAnimations;
}
