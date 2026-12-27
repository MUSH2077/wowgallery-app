import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_bottom_bar_policy.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import '../../shared/widgets/wow_toast.dart';
import 'source_bottom_bar_resolver.dart';
import 'source_settings.dart';
import 'source_widgets.dart';

/// Direct-manipulation visual studio for customizing a source instance's
/// internal bottom navigation bar:
/// - Live interactive preview of the source's bottom bar (1..5 tabs)
/// - Long-press any tab -> launcher jiggle mode with top-right red `×` delete
///   + confirmation + 2D shatter disintegration animation
/// - Drag tabs horizontally to reorder with magnetic slot snapping
/// - Bottom "可用入口库" (Available Entries Palette) to drag or tap-add
///   plugin destinations, direct entries, Local, or Settings.
class SourceBottomBarEditor extends StatefulWidget {
  const SourceBottomBarEditor(this.registry, this.instanceId, {super.key});

  final SourceRegistry registry;
  final String instanceId;

  @override
  State<SourceBottomBarEditor> createState() => _SourceBottomBarEditorState();
}

class _SourceBottomBarEditorState extends State<SourceBottomBarEditor>
    with SingleTickerProviderStateMixin {
  SourceDescription? _raw;
  SourceDescription? _effective;
  Object? _error;
  bool _loading = true;
  bool _editMode = false;
  int _previewSelected = 0;
  final List<({String id, int slotIndex})> _shatters = [];

  late final AnimationController _jiggleCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  @override
  void initState() {
    super.initState();
    _raw = widget.registry.cachedRawDescription(widget.instanceId);
    _effective = widget.registry.cachedDescription(widget.instanceId);
    if (_raw != null && _effective != null) _loading = false;
    widget.registry.capabilityPolicies.addListener(_onPolicyChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.registry.capabilityPolicies.removeListener(_onPolicyChanged);
    _jiggleCtrl.dispose();
    super.dispose();
  }

  void _onPolicyChanged() {
    if (mounted) unawaited(_load());
  }

  Future<void> _load() async {
    if (_raw == null && mounted) setState(() => _loading = true);
    try {
      SourceDescription raw;
      SourceDescription effective;
      try {
        raw = await widget.registry.rawSpecification(widget.instanceId);
        effective = await widget.registry.specification(widget.instanceId);
      } catch (_) {
        raw = await widget.registry.rawLocalSpecification(widget.instanceId);
        effective = await widget.registry.localSpecification(widget.instanceId);
      }
      if (!mounted) return;
      setState(() {
        _raw = raw;
        _effective = effective;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _enterEditMode() {
    if (_editMode) return;
    HapticFeedback.mediumImpact();
    setState(() => _editMode = true);
    if (!MediaQuery.disableAnimationsOf(context)) {
      unawaited(_jiggleCtrl.repeat());
    }
  }

  void _exitEditMode() {
    if (!_editMode) return;
    _jiggleCtrl.stop();
    setState(() => _editMode = false);
  }

  Future<void> _saveSlots(List<SourceBottomBarSlot> slots) async {
    try {
      await widget.registry.bottomBars.setConfig(
        widget.instanceId,
        SourceBottomBarConfig(customized: true, slots: slots),
      );
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _removeSlotWithShatter(
    List<ResolvedSourceBottomTab> currentTabs,
    int index,
  ) async {
    if (index < 0 || index >= currentTabs.length) return;
    final target = currentTabs[index];
    final isZh = HostStrings.locale.languageCode == 'zh';
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: isZh ? '移除「${target.label}」？' : 'Remove "${target.label}"?',
      message: target.isSettings
          ? (isZh
                ? '移除后将自动在插件顶栏右上角保留 ⚙ 设置入口，随时可返回设置，不会锁死。'
                : 'A top-bar Settings button will appear automatically so you are never locked out.')
          : (isZh
                ? '确认后将从插件内部底栏移回下方入口库，随时可重新拖入。'
                : 'This moves the tab back to the entry palette below.'),
      confirmLabel: isZh ? '确认移除' : 'Remove',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    HapticFeedback.heavyImpact();
    final burstId = '${target.id}:${DateTime.now().microsecondsSinceEpoch}';
    setState(() => _shatters.add((id: burstId, slotIndex: index)));

    final nextSlots = [
      for (var i = 0; i < currentTabs.length; i++)
        if (i != index) currentTabs[i].slot,
    ];
    await _saveSlots(nextSlots);
  }

  Future<void> _addOrMoveSlot(
    List<ResolvedSourceBottomTab> currentTabs,
    SourceBottomBarSlot slot, {
    int? insertAt,
  }) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final existingIdx = currentTabs.indexWhere((t) => t.id == slot.id);
    final slots = [for (final t in currentTabs) t.slot];

    if (existingIdx >= 0) {
      if (insertAt == null || insertAt == existingIdx) return;
      HapticFeedback.selectionClick();
      final moved = slots.removeAt(existingIdx);
      final clamped = insertAt.clamp(0, slots.length);
      slots.insert(clamped, moved);
      await _saveSlots(slots);
      return;
    }

    if (slots.length >= kMaxSourceBottomBarSlots) {
      showWowToast(
        context,
        isZh
            ? '底栏最多容纳 $kMaxSourceBottomBarSlots 个标签，请先长按移除一项'
            : 'Up to $kMaxSourceBottomBarSlots tabs allowed. Remove one first.',
      );
      return;
    }
    HapticFeedback.selectionClick();
    final clamped = (insertAt ?? slots.length).clamp(0, slots.length);
    slots.insert(clamped, slot);
    await _saveSlots(slots);
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);

    if (_loading && (_raw == null || _effective == null)) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && (_raw == null || _effective == null)) {
      return SourceFailure(_error!, retry: _load);
    }

    final raw = _raw!;
    final effective = _effective!;

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.registry.bottomBars,
        widget.registry.capabilityPolicies,
      ]),
      builder: (context, _) {
        final config = widget.registry.bottomBars.configFor(widget.instanceId);
        final resolved = SourceBottomBarResolver.resolve(effective, config);
        final tabs = resolved.tabs;
        final activeIds = {for (final t in tabs) t.id};
        final candidates = SourceBottomBarResolver.candidates(
          rawDescription: raw,
          effectiveDescription: effective,
          isZh: isZh,
        );
        final selectedIdx = _previewSelected.clamp(
          0,
          tabs.isEmpty ? 0 : tabs.length - 1,
        );

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _editMode ? _exitEditMode : null,
          child: Column(
            children: [
              // Top guidance + Edit Done / Reset actions
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                color: theme.colorScheme.surfaceContainerLow,
                child: Row(
                  children: [
                    Icon(
                      _editMode
                          ? Icons.open_with_rounded
                          : Icons.touch_app_outlined,
                      size: 16,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _editMode
                            ? (isZh
                                  ? '点右上角 × 粉碎移除 · 拖动标签左右磁吸换位'
                                  : 'Tap × to shatter-remove · Drag to reorder')
                            : (isZh
                                  ? '长按底栏标签编辑/拖动换位 · 下方拖入或轻点添加（${tabs.length}/$kMaxSourceBottomBarSlots）'
                                  : 'Long-press tabs to edit/reorder · Drag or tap below (${tabs.length}/$kMaxSourceBottomBarSlots)'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ),
                    if (_editMode)
                      FilledButton.tonal(
                        key: const ValueKey('bottom-bar-edit-done'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: _exitEditMode,
                        child: Text(isZh ? '完成' : 'Done'),
                      )
                    else if (config.customized)
                      TextButton.icon(
                        key: const ValueKey('bottom-bar-reset'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          unawaited(
                            widget.registry.bottomBars.reset(widget.instanceId),
                          );
                        },
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: Text(isZh ? '恢复默认' : 'Reset'),
                      ),
                  ],
                ),
              ),

              // Live Interactive Preview of the Source Bottom Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Safety status banners (AppBar settings fallback / auto-hide when <=1)
                    if (resolved.needsAppBarSettingsShortcut)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: WowSurfaceCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.settings_outlined,
                                size: 16,
                                color: tokens.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isZh
                                      ? '已从底栏移除「设置」：插件页顶栏右上角已自动保留 ⚙ 设置快捷入口。'
                                      : 'Settings removed from bar: a top-right ⚙ shortcut is automatically shown.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (!resolved.showBottomBar)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: WowSurfaceCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.fullscreen_rounded,
                                size: 16,
                                color: tokens.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isZh
                                      ? '当前仅剩 1 个标签：浏览时将自动隐藏底栏以最大化画面空间。'
                                      : 'Only 1 tab left: the bottom bar will auto-hide during browsing.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Interactive Dock Bar Canvas
                    DragTarget<SourceBottomBarSlot>(
                      key: const ValueKey('bottom-bar-preview-dock'),
                      onWillAcceptWithDetails: (_) => true,
                      onAcceptWithDetails: (details) =>
                          unawaited(_addOrMoveSlot(tabs, details.data)),
                      builder: (context, candidatesOver, _) {
                        final hovering = candidatesOver.isNotEmpty;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.surface,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                              color: hovering
                                  ? tokens.accent
                                  : tokens.border.withValues(alpha: 0.75),
                              width: hovering ? 2.0 : 1.0,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 20,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              for (var i = 0; i < tabs.length; i++)
                                Expanded(
                                  child: _buildPreviewTabSlot(
                                    context,
                                    tabs,
                                    i,
                                    selected: i == selectedIdx,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),

              const Divider(height: 1),

              // Bottom Available Entries Component Library
              Expanded(
                child: ListView(
                  key: const ValueKey('bottom-bar-palette'),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
                  children: [
                    _buildCandidateSection(
                      context,
                      title: isZh ? '插件聚合分区与栏目' : 'Plugin Sections & Tabs',
                      items: candidates
                          .where(
                            (c) =>
                                c.category == 'section' ||
                                c.category == 'destination',
                          )
                          .toList(),
                      activeIds: activeIds,
                      currentTabs: tabs,
                      isZh: isZh,
                    ),
                    _buildCandidateSection(
                      context,
                      title: isZh ? '插件独立作品流（直达）' : 'Direct Plugin Entries',
                      items: candidates
                          .where((c) => c.category == 'entry')
                          .toList(),
                      activeIds: activeIds,
                      currentTabs: tabs,
                      isZh: isZh,
                    ),
                    _buildCandidateSection(
                      context,
                      title: isZh ? '宿主本地与设置' : 'Host Local & Settings',
                      items: candidates
                          .where((c) => c.category == 'host')
                          .toList(),
                      activeIds: activeIds,
                      currentTabs: tabs,
                      isZh: isZh,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPreviewTabSlot(
    BuildContext context,
    List<ResolvedSourceBottomTab> tabs,
    int index, {
    required bool selected,
  }) {
    final tab = tabs[index];
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final slotShatters = _shatters.where((s) => s.slotIndex == index).toList();

    return DragTarget<SourceBottomBarSlot>(
      key: ValueKey('bottom-bar-slot:${tab.id}'),
      onWillAcceptWithDetails: (details) => details.data.id != tab.id,
      onAcceptWithDetails: (details) =>
          unawaited(_addOrMoveSlot(tabs, details.data, insertAt: index)),
      builder: (context, hovered, _) {
        final isHovered = hovered.isNotEmpty;
        final tabVisual = AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: isHovered
                ? tokens.accent.withValues(alpha: 0.24)
                : selected
                ? tokens.accent.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            border: isHovered
                ? Border.all(color: tokens.accent, width: 1.5)
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                tab.icon,
                size: 22,
                color: selected || isHovered ? tokens.accent : tokens.muted,
              ),
              const SizedBox(height: 3),
              Text(
                tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected || isHovered ? tokens.accent : tokens.muted,
                ),
              ),
            ],
          ),
        );

        final jiggled = WowJiggleDeleteBadge(
          editing: _editMode,
          jiggleAnimation: _jiggleCtrl,
          phase: index * 0.7,
          badgeOffset: const Offset(2, -4),
          deleteKey: ValueKey('bottom-bar-delete:${tab.id}'),
          onDelete: () => unawaited(_removeSlotWithShatter(tabs, index)),
          child: GestureDetector(
            onTap: () {
              if (!_editMode) setState(() => _previewSelected = index);
            },
            child: tabVisual,
          ),
        );

        final feedback = Material(
          color: Colors.transparent,
          child: Transform.scale(
            scale: 1.12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: tokens.accent, width: 1.6),
                boxShadow: [
                  BoxShadow(
                    color: tokens.accent.withValues(alpha: 0.3),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(tab.icon, size: 18, color: tokens.accent),
                  const SizedBox(width: 6),
                  Text(
                    tab.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        final draggable = _editMode
            ? Draggable<SourceBottomBarSlot>(
                key: ValueKey('bottom-bar-tab:${tab.id}'),
                data: tab.slot,
                feedback: feedback,
                childWhenDragging: Opacity(opacity: 0.25, child: tabVisual),
                child: jiggled,
              )
            : LongPressDraggable<SourceBottomBarSlot>(
                key: ValueKey('bottom-bar-tab:${tab.id}'),
                delay: const Duration(milliseconds: 350),
                data: tab.slot,
                onDragStarted: _enterEditMode,
                feedback: feedback,
                childWhenDragging: Opacity(opacity: 0.25, child: tabVisual),
                child: jiggled,
              );

        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            draggable,
            for (final burst in slotShatters)
              WowShatterBurst(
                key: ValueKey('bottom-bar-shatter:${burst.id}'),
                color: tokens.accent,
                size: 64,
                onCompleted: () {
                  if (mounted) {
                    setState(
                      () => _shatters.removeWhere((b) => b.id == burst.id),
                    );
                  }
                },
              ),
          ],
        );
      },
    );
  }

  Widget _buildCandidateSection(
    BuildContext context, {
    required String title,
    required List<BottomBarCandidate> items,
    required Set<String> activeIds,
    required List<ResolvedSourceBottomTab> currentTabs,
    required bool isZh,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                color: tokens.muted,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                _buildCandidateChip(
                  context,
                  item,
                  placed: activeIds.contains(item.slot.id),
                  currentTabs: currentTabs,
                  isZh: isZh,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCandidateChip(
    BuildContext context,
    BottomBarCandidate item, {
    required bool placed,
    required List<ResolvedSourceBottomTab> currentTabs,
    required bool isZh,
  }) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);

    final chipBody = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: !item.available
            ? theme.colorScheme.surfaceContainerLow
            : placed
            ? tokens.accent.withValues(alpha: 0.14)
            : tokens.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: placed && item.available
              ? tokens.accent.withValues(alpha: 0.6)
              : tokens.border.withValues(alpha: 0.7),
          width: 0.9,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            !item.available
                ? Icons.block_rounded
                : placed
                ? Icons.check_circle_rounded
                : item.icon,
            size: 16,
            color: !item.available
                ? tokens.muted.withValues(alpha: 0.5)
                : placed
                ? tokens.accent
                : theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: !item.available
                      ? tokens.muted.withValues(alpha: 0.65)
                      : placed
                      ? tokens.accent
                      : null,
                ),
              ),
              Text(
                !item.available
                    ? (isZh ? '已被能力开关关闭 · 点此开启' : 'Disabled by policy · Tap')
                    : item.subtitle,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  color: tokens.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (!item.available) {
      return GestureDetector(
        key: ValueKey('bottom-bar-palette-disabled:${item.slot.id}'),
        onTap: () => Navigator.of(context).push(
          wowBidirectionalRoute<void>(
            builder: (_) =>
                SourceSettings(widget.instanceId, section: 'capabilities'),
          ),
        ),
        child: chipBody,
      );
    }

    return Draggable<SourceBottomBarSlot>(
      key: ValueKey('bottom-bar-palette:${item.slot.id}'),
      data: item.slot,
      feedback: Material(
        color: Colors.transparent,
        child: Transform.scale(scale: 1.08, child: chipBody),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: chipBody),
      child: GestureDetector(
        onTap: () {
          if (!placed) {
            unawaited(_addOrMoveSlot(currentTabs, item.slot));
          }
        },
        child: chipBody,
      ),
    );
  }
}
