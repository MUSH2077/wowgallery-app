import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_tab_bar_policy.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_toast.dart';
import 'creator_library_screen.dart';
import 'gallery_library.dart';
import 'local_favorites_screen.dart';
import 'primary_navigation_view.dart';
import 'source_download_screen.dart';
import 'source_local_scope.dart';
import 'source_widgets.dart';

class SourceLocalScreen extends ConsumerStatefulWidget {
  const SourceLocalScreen(this.instanceId, {super.key});
  final String instanceId;

  @override
  ConsumerState<SourceLocalScreen> createState() => _SourceLocalScreenState();
}

class _SourceLocalScreenState extends ConsumerState<SourceLocalScreen>
    with TickerProviderStateMixin {
  String _activeTabId = kSourceLocalTabs.first.id;
  final Set<String> _opened = {kSourceLocalTabs.first.id};
  TabController? _tabs;
  int _tabsLength = 0;
  bool _reduced = false;
  SourceRegistry? _registry;
  List<SourceLocalTabItem> _visibleTabs = kSourceLocalTabs;
  List<SourceLocalTabItem> _hiddenTabs = const [];

  void _attachRegistry(SourceRegistry registry) {
    if (identical(_registry, registry)) return;
    _registry?.tabBars.removeListener(_onTabBarsChanged);
    _registry = registry;
    registry.tabBars.addListener(_onTabBarsChanged);
    _recomputeTabs();
  }

  void _onTabBarsChanged() {
    if (!mounted) return;
    setState(() {
      _recomputeTabs();
      _ensureTabController();
    });
  }

  void _recomputeTabs() {
    final store = _registry?.tabBars;
    if (store == null) {
      _visibleTabs = kSourceLocalTabs;
      _hiddenTabs = const [];
      return;
    }
    final resolved = store
        .layoutFor(widget.instanceId, SourceTabBarStore.localTabsScope)
        .resolve(kSourceLocalTabs, (t) => t.id, minVisible: 1);
    _visibleTabs = resolved.visible;
    _hiddenTabs = resolved.hidden;
    if (_visibleTabs.isNotEmpty &&
        !_visibleTabs.any((t) => t.id == _activeTabId)) {
      _activeTabId = _visibleTabs.first.id;
      _opened.add(_activeTabId);
    }
  }

  int get _activeIndex {
    final idx = _visibleTabs.indexWhere((t) => t.id == _activeTabId);
    return idx < 0 ? 0 : idx;
  }

  void _ensureTabController() {
    final desiredLength = _visibleTabs.isEmpty ? 1 : _visibleTabs.length;
    final desiredIndex = _activeIndex.clamp(0, desiredLength - 1);
    if (_tabs == null || _tabsLength != desiredLength) {
      final previous = _tabs;
      _tabsLength = desiredLength;
      _tabs = TabController(
        length: desiredLength,
        initialIndex: desiredIndex,
        animationDuration: _reduced
            ? Duration.zero
            : WowDesignTokens.fastMotion,
        vsync: this,
      );
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    } else if (_tabs!.index != desiredIndex) {
      _tabs!.index = desiredIndex;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (_tabs == null || reduced != _reduced) {
      _reduced = reduced;
      _tabsLength =
          0; // force controller rebuild with updated animationDuration
      _ensureTabController();
    }
  }

  void _selectTab(int value) {
    if (value < 0 || value >= _visibleTabs.length) return;
    final nextId = _visibleTabs[value].id;
    if (nextId == _activeTabId) return;
    setState(() {
      _opened.add(nextId);
      _activeTabId = nextId;
    });
    _tabs?.animateTo(value);
  }

  Future<void> _reorderTab(int oldIndex, int newIndex) async {
    final store = _registry?.tabBars;
    if (store == null) return;
    await store.reorder(
      widget.instanceId,
      SourceTabBarStore.localTabsScope,
      [for (final t in _visibleTabs) t.id],
      oldIndex,
      newIndex,
    );
  }

  Future<void> _removeTab(String tabId) async {
    final store = _registry?.tabBars;
    if (store == null) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final hidden = await store.hide(
      widget.instanceId,
      SourceTabBarStore.localTabsScope,
      tabId,
      allIds: [for (final t in kSourceLocalTabs) t.id],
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
    final store = _registry?.tabBars;
    if (store == null) return;
    final isZh = HostStrings.locale.languageCode == 'zh';
    final allIds = [for (final t in kSourceLocalTabs) t.id];
    await showWowActionSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final layout = store.layoutFor(
            widget.instanceId,
            SourceTabBarStore.localTabsScope,
          );
          final resolved = layout.resolve(
            kSourceLocalTabs,
            (t) => t.id,
            minVisible: 1,
          );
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
                            isZh ? '管理本地分页' : 'Manage local tabs',
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!layout.isDefault)
                          TextButton(
                            key: const ValueKey('local-tabs-restore-default'),
                            onPressed: () async {
                              await store.resetScope(
                                widget.instanceId,
                                SourceTabBarStore.localTabsScope,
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
                        for (final tab in kSourceLocalTabs)
                          SwitchListTile(
                            key: ValueKey('local-tab-toggle:${tab.id}'),
                            dense: true,
                            title: Text(tab.label),
                            value: visibleIds.contains(tab.id),
                            onChanged: (enabled) async {
                              if (enabled) {
                                await store.restore(
                                  widget.instanceId,
                                  SourceTabBarStore.localTabsScope,
                                  tab.id,
                                );
                              } else {
                                final ok = await store.hide(
                                  widget.instanceId,
                                  SourceTabBarStore.localTabsScope,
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

  Widget _buildPane(SourceRegistry registry, String tabId) => switch (tabId) {
    'library' => const LocalFavoritesScreen(),
    'creators' => const CreatorLibraryScreen(),
    'downloads' => const SourceDownloadScreen(),
    _ => GalleryLibrary(registry, widget.instanceId),
  };

  @override
  void dispose() {
    _registry?.tabBars.removeListener(_onTabBarsChanged);
    _tabs?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ref
        .watch(sourceRegistryProvider)
        .when(
          loading: () =>
              const Scaffold(body: Center(child: CircularProgressIndicator())),
          error: (error, _) => Scaffold(body: SourceFailure(error)),
          data: (registry) {
            _attachRegistry(registry);
            _ensureTabController();
            final activeIndex = _activeIndex;
            return SourceLocalScope(
              instanceId: widget.instanceId,
              index: activeIndex,
              tabsList: _visibleTabs,
              hiddenCount: _hiddenTabs.length,
              onSelected: _selectTab,
              onReorder: (oldIdx, newIdx) =>
                  unawaited(_reorderTab(oldIdx, newIdx)),
              onRemove: (tabId) => unawaited(_removeTab(tabId)),
              onManage: () => unawaited(_openTabManager(context)),
              child: PrimaryNavigationViewport(
                controller: _tabs!,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final tab in _visibleTabs)
                    if (!_opened.contains(tab.id))
                      SizedBox.expand(key: ValueKey('local-pane:${tab.id}'))
                    else
                      TickerMode(
                        key: ValueKey('local-pane:${tab.id}'),
                        enabled: tab.id == _activeTabId,
                        child: ExcludeSemantics(
                          excluding: tab.id != _activeTabId,
                          child: ExcludeFocus(
                            excluding: tab.id != _activeTabId,
                            child: IgnorePointer(
                              ignoring: tab.id != _activeTabId,
                              child: HeroMode(
                                enabled: tab.id == _activeTabId,
                                child: _buildPane(registry, tab.id),
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            );
          },
        );
  }
}
