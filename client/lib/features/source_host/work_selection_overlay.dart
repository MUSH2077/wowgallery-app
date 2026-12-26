import 'package:wowgallery/plugins/source_media_policy.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../library/external_entity.dart';
import '../../library/library_providers.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_deck_motion.dart';
import '../../shared/widgets/wow_selection_bar.dart';
import '../../shared/widgets/wow_card_selection_drag.dart';
import '../wowpaper/wallpaper_local_media.dart';
import '../wowpaper/wallpaper_queue_screen.dart';
import 'cancellable_source_image.dart';
import 'external_entity_actions.dart';
import 'gallery_preview_origin.dart';
import 'gallery_video.dart' show GalleryVideoHandoff;
import 'gallery_work_preview.dart';
import 'source_widgets.dart';
import 'work_multipage_prefetcher.dart';
import '../../shared/widgets/wow_toast.dart';

export '../../shared/widgets/wow_deck_motion.dart';
export '../../shared/widgets/wow_selection_bar.dart' show workSelectionBarDepth;

part 'work_selection_deck.dart';

String workSelectionKey(WorkRef ref) => '${ref.instanceId}\u0000${ref.id}';

Size computePreviewCardSize(SourceWork work, Size viewport, {int page = 0}) {
  final maxW = (viewport.width - 48).clamp(1.0, 420.0);
  final maxH = (viewport.height * 0.56).clamp(1.0, 520.0);
  final minW = math.min(160.0, maxW);
  final minH = math.min(160.0, maxH);
  final asset = work.assets.elementAtOrNull(page);
  final rawW = (asset?['width'] as num?)?.toDouble();
  final rawH = (asset?['height'] as num?)?.toDouble();
  if (rawW != null && rawH != null && rawW > 0 && rawH > 0) {
    final ratio = (rawW / rawH).clamp(0.45, 2.2);
    double w = maxW;
    double h = w / ratio;
    if (h > maxH) {
      h = maxH;
      w = h * ratio;
    }
    return Size(w.clamp(minW, maxW), h.clamp(minH, maxH));
  }
  final isVideo =
      (asset == null && work.type == 'video') ||
      (asset != null &&
          SourceMediaItem.fromJson(asset).kind == SourceMediaKind.video);
  if (isVideo) {
    const ratio = 16 / 9;
    final h = math.min(maxW / ratio, maxH);
    return Size((h * ratio).clamp(minW, maxW), h.clamp(minH, maxH));
  }
  return Size(maxW, math.min(maxW, maxH));
}

/// Shared visual and gesture scaffold for record previews. Card framing,
/// pull-down dismiss, and
/// bottom glass action pill stay 100% unified while remaining compact on small
/// viewports and landscape screens.
class WowUnifiedPreviewScaffold extends StatefulWidget {
  const WowUnifiedPreviewScaffold({
    required this.media,
    required this.bottomActions,
    this.badgeLabel,
    this.title,
    this.hint,
    this.onClose,
    this.maxWidth = 560,
    this.maxHeightFraction = 0.86,
    this.mediaHeightFraction = 0.65,
    super.key,
  });

  final Widget media;
  final Widget bottomActions;
  final String? badgeLabel;
  final String? title;
  final String? hint;
  final VoidCallback? onClose;
  final double maxWidth;
  final double maxHeightFraction;
  final double mediaHeightFraction;

  @override
  State<WowUnifiedPreviewScaffold> createState() =>
      _WowUnifiedPreviewScaffoldState();
}

class _WowUnifiedPreviewScaffoldState extends State<WowUnifiedPreviewScaffold>
    with SingleTickerProviderStateMixin {
  double _pullDy = 0;
  late final AnimationController _pullReset;

  @override
  void initState() {
    super.initState();
    _pullReset = AnimationController(
      vsync: this,
      duration: WowDesignTokens.standardMotion,
    );
  }

  @override
  void dispose() {
    _pullReset.dispose();
    super.dispose();
  }

  void _resetPull() {
    final start = _pullDy;
    _pullReset.reset();
    void tick() {
      if (!mounted) return;
      setState(() {
        _pullDy =
            start * (1.0 - Curves.easeOutBack.transform(_pullReset.value));
      });
    }

    _pullReset.addListener(tick);
    _pullReset.forward().whenComplete(() {
      _pullReset.removeListener(tick);
      if (mounted) setState(() => _pullDy = 0);
    });
  }

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final showHeader =
        (widget.badgeLabel != null && widget.badgeLabel!.isNotEmpty) ||
        (widget.title != null && widget.title!.isNotEmpty);

    return SafeArea(
      child: Dialog(
        key: const Key('card-preview-dialog'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(WowDesignTokens.space20),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maximum = math.min(
              MediaQuery.sizeOf(context).height * widget.maxHeightFraction,
              constraints.maxHeight,
            );
            final width = math.min(widget.maxWidth, constraints.maxWidth);
            final panel = SizedBox(
              key: const Key('card-preview-panel'),
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maximum),
                child: GestureDetector(
                  onVerticalDragUpdate: (d) {
                    if (d.delta.dy > 0 || _pullDy > 0) {
                      setState(
                        () =>
                            _pullDy = (_pullDy + d.delta.dy).clamp(0.0, 240.0),
                      );
                    }
                  },
                  onVerticalDragEnd: (d) {
                    if (_pullDy > 85 || (d.primaryVelocity ?? 0) > 500) {
                      _close();
                    } else {
                      _resetPull();
                    }
                  },
                  child: Transform.translate(
                    offset: Offset(0, _pullDy),
                    child: Transform.scale(
                      scale: (1.0 - (_pullDy.clamp(0.0, 240.0) / 960.0)).clamp(
                        0.82,
                        1.0,
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showHeader) ...[
                              Row(
                                children: [
                                  if (widget.badgeLabel != null &&
                                      widget.badgeLabel!.isNotEmpty)
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: tokens.glassFill,
                                        borderRadius: BorderRadius.circular(
                                          WowDesignTokens.pillRadius,
                                        ),
                                        border: Border.all(
                                          color: tokens.glassBorder,
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          widget.badgeLabel!,
                                          style: theme.textTheme.labelLarge
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                    ),
                                  if (widget.title != null &&
                                      widget.title!.isNotEmpty) ...[
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        widget.title!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(color: Colors.white),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: WowDesignTokens.space8),
                            ],
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: maximum * widget.mediaHeightFraction,
                              ),
                              child: widget.media,
                            ),
                            const SizedBox(height: WowDesignTokens.space8),
                            if (widget.hint != null &&
                                widget.hint!.isNotEmpty) ...[
                              Text(
                                widget.hint!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.8),
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: WowDesignTokens.space8),
                            ],
                            WowGlassSurface(
                              borderRadius: BorderRadius.circular(
                                WowDesignTokens.pillRadius,
                              ),
                              padding: const EdgeInsets.all(
                                WowDesignTokens.space8,
                              ),
                              child: Material(
                                type: MaterialType.transparency,
                                child: widget.bottomActions,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            if (reduced) return panel;
            return TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: WowDesignTokens.fastMotion,
              curve: WowDesignTokens.outQuintEnter,
              builder: (context, t, child) => Opacity(
                opacity: (0.4 + 0.6 * t).clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: 0.94 + 0.06 * t,
                  alignment: Alignment.center,
                  child: child,
                ),
              ),
              child: panel,
            );
          },
        ),
      ),
    );
  }
}

/// Opens an exact asset when the preview has a page selection. The callback
/// owns the pixel and playback handles and releases them if navigation is skipped.
typedef WorkOpenDetailCallback =
    void Function(
      GalleryPreviewOrigin? origin, {
      WorkMultiPagePrefetcher? prefetcher,
      SourceWork? work,
      String? assetId,
      int pageIndex,
      GalleryVideoHandoff? videoHandoff,
    });

class WorkPeekActionsConfig {
  const WorkPeekActionsConfig({
    required this.entity,
    required this.liveItems,
    required this.isCurrent,
    required this.onAction,
    required this.onExternalAction,
  });
  final ExternalEntity? Function() entity;
  final Widget liveItems;
  final bool Function() isCurrent;
  final Future<void> Function(
    String action, {
    GalleryPreviewOrigin? Function(String assetId)? captureEditorSource,
  })
  onAction;
  final Future<void> Function((SourceInstance, SourceExternalAction))
  onExternalAction;
}

class _RegisteredWorkCard {
  _RegisteredWorkCard({
    required this.work,
    required this.context,
    required this.waitForPreviewRelease,
    this.onOpenDetail,
    this.onOpenMoreMenu,
    this.captureOrigin,
    this.captureMediaRect,
    this.peekActions,
  });

  final SourceWork work;
  final BuildContext context;
  final bool waitForPreviewRelease;
  final WorkOpenDetailCallback? onOpenDetail;
  final VoidCallback? onOpenMoreMenu;
  final GalleryPreviewOrigin? Function()? captureOrigin;
  final Rect? Function()? captureMediaRect;
  final WorkPeekActionsConfig? peekActions;

  Rect? captureRect() => wowSelectionCardBounds(context);
}

enum WorkDragEndKind { none, singleQuickPreview, flyIntoCapsule }

class WorkDragEndOutcome {
  const WorkDragEndOutcome({
    required this.kind,
    this.singleWork,
    this.singleRect,
    this.flyItems = const [],
  });

  const WorkDragEndOutcome.none() : this(kind: WorkDragEndKind.none);

  final WorkDragEndKind kind;
  final SourceWork? singleWork;
  final Rect? singleRect;
  final List<(SourceWork, Rect)> flyItems;
}

/// Manages work multi-selection, continuous drag-to-select, and card geometry
/// registration for smooth spring fly-in and stack preview transitions.
class WorkSelectionController extends ChangeNotifier {
  final Map<String, SourceWork> _selected = <String, SourceWork>{};
  final Map<String, _RegisteredWorkCard> _cards =
      <String, _RegisteredWorkCard>{};

  String? _scopeKey;
  final _sweep = WowCardSelectionSweep();
  bool _wasActiveBeforeDrag = false;
  SourceWork? _dragAnchorWork;
  final List<String> _newlySelectedInDrag = <String>[];

  /// Fires immediately when a card is selected (`selected == true`) or
  /// deselected (`selected == false`) during tap or drag multi-selection so
  /// [WorkSelectionHost] can launch an instant fly-in / fly-out animation.
  void Function(SourceWork work, Rect cardRect, bool selected)?
  onSelectionFlight;
  void Function(SourceWork, {required bool priority})? onPrefetch;
  VoidCallback? onSelectionCleared;
  bool _capsuleVisible = false;

  /// Isolated notifiers for preview-only state so opening, swiping, or closing
  /// the stack preview never triggers rebuilds or animations on background
  /// [WorkSelectionCardWrapper] grid cards.
  final ValueNotifier<bool> previewOpenNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> capsuleCardsHiddenNotifier = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<int> previewIndexNotifier = ValueNotifier<int>(0);

  bool get active => _selected.isNotEmpty;
  int get count => _selected.length;
  bool get isDragSelecting => _sweep.active;
  bool get previewOpen => previewOpenNotifier.value;
  bool get capsuleCardsHidden => capsuleCardsHiddenNotifier.value;
  int get previewIndex => _selected.isEmpty
      ? 0
      : previewIndexNotifier.value.clamp(0, _selected.length - 1);
  bool get showSelectionBar =>
      active && _capsuleVisible && !previewOpenNotifier.value;
  bool get shouldHideBottomNav => active && _capsuleVisible;

  @override
  void dispose() {
    previewOpenNotifier.dispose();
    capsuleCardsHiddenNotifier.dispose();
    previewIndexNotifier.dispose();
    super.dispose();
  }

  List<SourceWork> get selectedWorks => List.unmodifiable(_selected.values);
  List<WorkRef> get selectedRefs =>
      _selected.values.map((w) => w.ref).toList(growable: false);

  bool isSelected(WorkRef ref) => _selected.containsKey(workSelectionKey(ref));

  void syncScope(String scopeKey) {
    if (_scopeKey == scopeKey) return;
    _scopeKey = scopeKey;
    onSelectionCleared?.call();
    if (_selected.isNotEmpty || _sweep.active || previewOpenNotifier.value) {
      _selected.clear();
      _sweep.end();
      previewOpenNotifier.value = false;
      _capsuleVisible = false;
      capsuleCardsHiddenNotifier.value = false;
      previewIndexNotifier.value = 0;
      _newlySelectedInDrag.clear();
      notifyListeners();
    }
  }

  void registerCard({
    required SourceWork work,
    required BuildContext context,
    bool waitForPreviewRelease = false,
    WorkOpenDetailCallback? onOpenDetail,
    VoidCallback? onOpenMoreMenu,
    GalleryPreviewOrigin? Function()? captureOrigin,
    Rect? Function()? captureMediaRect,
    WorkPeekActionsConfig? peekActions,
  }) {
    final key = workSelectionKey(work.ref);
    _cards[key] = _RegisteredWorkCard(
      work: work,
      context: context,
      waitForPreviewRelease: waitForPreviewRelease,
      onOpenDetail: onOpenDetail,
      onOpenMoreMenu: onOpenMoreMenu,
      captureOrigin: captureOrigin,
      captureMediaRect: captureMediaRect,
      peekActions: peekActions,
    );
    if (_selected.containsKey(key)) {
      _selected[key] = work;
    }
  }

  void unregisterCard(WorkRef ref, BuildContext context) {
    final key = workSelectionKey(ref);
    final existing = _cards[key];
    if (existing != null && identical(existing.context, context)) {
      _cards.remove(key);
    }
  }

  Rect? captureRect(WorkRef ref) =>
      _cards[workSelectionKey(ref)]?.captureRect();

  WorkOpenDetailCallback? openDetailCallback(WorkRef ref) =>
      _cards[workSelectionKey(ref)]?.onOpenDetail;

  VoidCallback? openMoreMenuCallback(WorkRef ref) =>
      _cards[workSelectionKey(ref)]?.onOpenMoreMenu;

  WorkPeekActionsConfig? peekActionsFor(WorkRef ref) =>
      _cards[workSelectionKey(ref)]?.peekActions;

  GalleryPreviewOrigin? captureOrigin(WorkRef ref) =>
      _cards[workSelectionKey(ref)]?.captureOrigin?.call();

  Rect? captureMediaRect(WorkRef ref) =>
      _cards[workSelectionKey(ref)]?.captureMediaRect?.call();

  void _syncPreviewWindowToLatest() {
    previewIndexNotifier.value = _selected.isEmpty
        ? 0
        : math.max(0, _selected.length - 3);
  }

  void _emitFlight(SourceWork work, {required bool selected}) {
    final handler = onSelectionFlight;
    if (handler == null) return;
    final rect = captureRect(work.ref);
    if (rect != null) {
      handler(work, rect, selected);
    }
  }

  void toggle(SourceWork work) {
    final key = workSelectionKey(work.ref);
    final bool selected;
    if (_selected.containsKey(key)) {
      _selected.remove(key);
      selected = false;
      if (_selected.isEmpty) {
        _capsuleVisible = false;
        onSelectionCleared?.call();
      }
    } else {
      _selected[key] = work;
      selected = true;
      _capsuleVisible = true;
      onPrefetch?.call(work, priority: false);
    }
    _syncPreviewWindowToLatest();
    HapticFeedback.selectionClick();
    notifyListeners();
    _emitFlight(work, selected: selected);
  }

  void selectAll(Iterable<SourceWork> works) {
    var changed = false;
    for (final work in works) {
      final key = workSelectionKey(work.ref);
      if (!_selected.containsKey(key)) {
        _selected[key] = work;
        changed = true;
      }
    }
    if (_selected.isNotEmpty) _capsuleVisible = true;
    if (changed) {
      for (final work in _selected.values.toList().reversed.take(3)) {
        onPrefetch?.call(work, priority: false);
      }
      _syncPreviewWindowToLatest();
      notifyListeners();
    }
  }

  void remove(WorkRef ref) {
    final key = workSelectionKey(ref);
    if (_selected.remove(key) != null) {
      if (_selected.isEmpty) {
        onSelectionCleared?.call();
        _capsuleVisible = false;
        capsuleCardsHiddenNotifier.value = false;
        previewIndexNotifier.value = 0;
      } else if (previewOpenNotifier.value) {
        previewIndexNotifier.value = previewIndexNotifier.value.clamp(
          0,
          _selected.length - 1,
        );
      } else {
        _syncPreviewWindowToLatest();
      }
      notifyListeners();
    }
  }

  void clear() {
    onSelectionCleared?.call();
    if (_selected.isEmpty && !_capsuleVisible) return;
    _selected.clear();
    _sweep.end();
    _capsuleVisible = false;
    capsuleCardsHiddenNotifier.value = false;
    previewIndexNotifier.value = 0;
    _newlySelectedInDrag.clear();
    notifyListeners();
  }

  void showCapsule() {
    if (active && !_capsuleVisible) {
      _capsuleVisible = true;
      notifyListeners();
    }
  }

  void setPreviewOpen(bool value) {
    if (previewOpenNotifier.value == value) return;
    previewOpenNotifier.value = value;
  }

  void setCapsuleCardsHidden(bool value) {
    if (capsuleCardsHiddenNotifier.value == value) return;
    capsuleCardsHiddenNotifier.value = value;
  }

  void setPreviewIndex(int value) {
    final clamped = _selected.isEmpty
        ? 0
        : value.clamp(0, _selected.length - 1);
    if (previewIndexNotifier.value == clamped) return;
    previewIndexNotifier.value = clamped;
  }

  /// Begins a long-press selection / drag-select sweep on [work].
  void startDragSelect(SourceWork work) {
    final key = workSelectionKey(work.ref);
    _wasActiveBeforeDrag = active && _capsuleVisible;
    _dragAnchorWork = work;
    _newlySelectedInDrag.clear();
    _sweep.begin(
      key,
      selecting: !_wasActiveBeforeDrag || !_selected.containsKey(key),
    );
    _applySelection(key, work, _sweep.selecting);
    if (_sweep.selecting) onPrefetch?.call(work, priority: true);
    _syncPreviewWindowToLatest();
    HapticFeedback.mediumImpact();
    notifyListeners();
    if (_wasActiveBeforeDrag) {
      _emitFlight(work, selected: _sweep.selecting);
    }
  }

  /// Updates an active drag-select session with the current global pointer position.
  void updateDragSelect(Offset globalPosition) {
    final wasCrossed = _sweep.crossedCard;
    final hitKey = _sweep.visit(
      globalPosition,
      _cards.entries.map((entry) => (entry.key, entry.value.captureRect())),
    );
    if (hitKey == null) return;
    final card = _cards[hitKey]!;
    final wasFirstMultiTransition = !wasCrossed;
    _capsuleVisible = true;
    final changed = _applySelection(hitKey, card.work, _sweep.selecting);
    _syncPreviewWindowToLatest();
    HapticFeedback.selectionClick();
    notifyListeners();
    if (wasFirstMultiTransition &&
        !_wasActiveBeforeDrag &&
        _dragAnchorWork != null) {
      _emitFlight(_dragAnchorWork!, selected: _sweep.selecting);
    }
    if (changed) {
      if (_sweep.selecting) onPrefetch?.call(card.work, priority: false);
      _emitFlight(card.work, selected: _sweep.selecting);
    }
  }

  WorkDragEndOutcome finishDragSelect() {
    if (!_sweep.active) return const WorkDragEndOutcome.none();
    final draggedMulti = _sweep.crossedCard;
    _sweep.end();
    final wasActive = _wasActiveBeforeDrag;
    final newlySelected = List<String>.from(_newlySelectedInDrag);
    _newlySelectedInDrag.clear();

    if (_selected.isEmpty) {
      _capsuleVisible = false;
      notifyListeners();
      return const WorkDragEndOutcome.none();
    }

    // Long-press without dragging onto another card from idle -> direct single preview!
    if (!wasActive && !draggedMulti && _selected.length == 1) {
      final only = _selected.values.first;
      final rect = captureRect(only.ref);
      _capsuleVisible = false;
      notifyListeners();
      return WorkDragEndOutcome(
        kind: WorkDragEndKind.singleQuickPreview,
        singleWork: only,
        singleRect: rect,
      );
    }

    // Multi-select drag or subsequent drag -> fly newest selected cards into capsule!
    _capsuleVisible = true;
    _syncPreviewWindowToLatest();
    final flyItems = <(SourceWork, Rect)>[];
    final rawKeys = newlySelected.isNotEmpty
        ? newlySelected
        : _selected.keys.toList(growable: false);
    final sourceKeys = rawKeys.length > 5
        ? rawKeys.sublist(rawKeys.length - 5)
        : rawKeys;
    for (final key in sourceKeys) {
      final work = _selected[key];
      final rect = _cards[key]?.captureRect();
      if (work != null && rect != null) {
        flyItems.add((work, rect));
      }
    }
    notifyListeners();
    return WorkDragEndOutcome(
      kind: WorkDragEndKind.flyIntoCapsule,
      flyItems: flyItems,
    );
  }

  bool _applySelection(String key, SourceWork work, bool select) {
    if (select) {
      final added = !_selected.containsKey(key);
      _selected[key] = work;
      if (added) _newlySelectedInDrag.add(key);
      return added;
    } else {
      return _selected.remove(key) != null;
    }
  }
}

class WorkSelectionScope extends InheritedNotifier<WorkSelectionController> {
  const WorkSelectionScope({
    required WorkSelectionController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static WorkSelectionController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WorkSelectionScope>()
      ?.notifier;

  static WorkSelectionController? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkSelectionScope>()?.notifier;
}

/// Wraps a work card to register its bounds & callbacks with [WorkSelectionScope]
/// and render a crisp selection ring + checkmark badge when multi-select is active.
class WorkSelectionCardWrapper extends StatefulWidget {
  const WorkSelectionCardWrapper({
    required this.work,
    required this.child,
    this.waitForPreviewRelease = false,
    this.onOpenDetail,
    this.onOpenMoreMenu,
    this.captureOrigin,
    this.captureMediaRect,
    this.peekActions,
    super.key,
  });

  final SourceWork work;
  final Widget child;
  // An external open callback cannot borrow the existing playback pool.
  final bool waitForPreviewRelease;
  final WorkOpenDetailCallback? onOpenDetail;
  final VoidCallback? onOpenMoreMenu;
  final GalleryPreviewOrigin? Function()? captureOrigin;
  final Rect? Function()? captureMediaRect;
  final WorkPeekActionsConfig? peekActions;

  @override
  State<WorkSelectionCardWrapper> createState() =>
      _WorkSelectionCardWrapperState();
}

class _WorkSelectionCardWrapperState extends State<WorkSelectionCardWrapper> {
  WorkSelectionController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = WorkSelectionScope.maybeOf(context);
    if (!identical(_controller, next)) {
      _controller?.unregisterCard(widget.work.ref, context);
      _controller = next;
    }
    _register();
  }

  @override
  void didUpdateWidget(covariant WorkSelectionCardWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.ref != widget.work.ref) {
      _controller?.unregisterCard(oldWidget.work.ref, context);
    }
    _register();
  }

  void _register() {
    _controller?.registerCard(
      work: widget.work,
      context: context,
      waitForPreviewRelease: widget.waitForPreviewRelease,
      onOpenDetail: widget.onOpenDetail,
      onOpenMoreMenu: widget.onOpenMoreMenu,
      captureOrigin: widget.captureOrigin,
      captureMediaRect: widget.captureMediaRect,
      peekActions: widget.peekActions,
    );
  }

  @override
  void dispose() {
    _controller?.unregisterCard(widget.work.ref, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    final selected = controller.isSelected(widget.work.ref);
    // Keep background selection chrome steady while stack preview opens/closes
    // so 20+ grid cards never fire simultaneous AnimatedOpacity/Scale tickers.
    final showChrome =
        controller.shouldHideBottomNav || controller.isDragSelecting;
    final scheme = Theme.of(context).colorScheme;

    return AnimatedScale(
      scale: selected ? 0.94 : 1.0,
      duration: WowDesignTokens.standardMotion,
      curve: WowDesignTokens.outQuintEnter,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: selected ? 1.0 : 0.0,
                duration: WowDesignTokens.fastMotion,
                curve: WowDesignTokens.outQuintEnter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.controlRadius,
                    ),
                    border: Border.all(color: scheme.primary, width: 2.5),
                    color: scheme.primary.withValues(alpha: 0.12),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 6,
            right: 6,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: showChrome ? 1.0 : 0.0,
                duration: WowDesignTokens.fastMotion,
                curve: WowDesignTokens.outQuintEnter,
                child: AnimatedScale(
                  scale: showChrome ? 1.0 : 0.65,
                  duration: WowDesignTokens.fastMotion,
                  curve: WowDesignTokens.outQuintEnter,
                  child: AnimatedContainer(
                    duration: WowDesignTokens.fastMotion,
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected
                          ? scheme.primary
                          : Colors.black.withValues(alpha: 0.36),
                      border: Border.all(
                        color: selected
                            ? scheme.onPrimary
                            : Colors.white.withValues(alpha: 0.85),
                        width: 1.8,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: scheme.onPrimary,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class WorkBatchAction {
  const WorkBatchAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
    this.openFromPreview,
  });

  final IconData icon;
  final String label;
  final FutureOr<void> Function(List<SourceWork> works) onPressed;
  final Future<void> Function(SourceWork work, GalleryPreviewOrigin? origin)?
  openFromPreview;
  final bool destructive;
}

/// Host container that enables long-press drag-to-select, spring fly-in to a
/// fanned bottom stack capsule, and physical stack preview over any gallery view.
class WorkSelectionHost extends ConsumerStatefulWidget {
  const WorkSelectionHost({
    required this.registry,
    required this.scopeKey,
    required this.child,
    this.scrollController,
    this.allLoadedWorks,
    this.batchActionsBuilder,
    this.controller,
    this.bottomInset = 0,
    super.key,
  });

  final SourceRegistry registry;
  final String scopeKey;
  final Widget child;
  final ScrollController? scrollController;
  final List<SourceWork> Function()? allLoadedWorks;
  final List<WorkBatchAction> Function(
    BuildContext context,
    List<SourceWork> selected,
  )?
  batchActionsBuilder;
  final WorkSelectionController? controller;
  final double bottomInset;

  @override
  ConsumerState<WorkSelectionHost> createState() => _WorkSelectionHostState();
}

class _WorkSelectionHostState extends ConsumerState<WorkSelectionHost>
    with TickerProviderStateMixin {
  late final WorkSelectionController _controller;
  late final bool _ownsController;
  late WorkMultiPagePrefetcher _prefetcher;
  PageRoute<_StackPreviewExitAction>? _stackRoute;
  final GlobalKey _capsuleKey = GlobalKey();

  OverlayEntry? _flyOverlay;
  final List<_LiveCardFlight> _activeFlights = <_LiveCardFlight>[];
  int _nextFlightId = 0;
  Rect? _lastKnownCapsuleRect;
  late final AnimationController _capsulePulse;
  bool _reportedBarVisible = false;

  void _syncSelectionBarDepth() {
    final visible = _controller.shouldHideBottomNav;
    if (visible == _reportedBarVisible) return;
    _reportedBarVisible = visible;
    final delta = visible ? 1 : -1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      workSelectionBarDepth.value = math.max(
        0,
        workSelectionBarDepth.value + delta,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? WorkSelectionController();
    _controller.syncScope(widget.scopeKey);
    _controller.addListener(_syncSelectionBarDepth);
    _controller.onSelectionFlight = _launchCardFlight;
    _prefetcher = WorkMultiPagePrefetcher(widget.registry);
    _controller.onPrefetch = _prefetch;
    _controller.onSelectionCleared = _clearPrefetch;
    _capsulePulse = AnimationController(
      vsync: this,
      duration: WowDesignTokens.standardMotion,
    );
  }

  @override
  void didUpdateWidget(covariant WorkSelectionHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry) {
      _prefetcher.dispose();
      _prefetcher = WorkMultiPagePrefetcher(widget.registry);
      _controller.clear();
    }
    _controller.syncScope(widget.scopeKey);
  }

  @override
  void dispose() {
    if (identical(_controller.onSelectionFlight, _launchCardFlight)) {
      _controller.onSelectionFlight = null;
    }
    _controller.removeListener(_syncSelectionBarDepth);
    if (_controller.onPrefetch == _prefetch) _controller.onPrefetch = null;
    if (_controller.onSelectionCleared == _clearPrefetch) {
      _controller.onSelectionCleared = null;
    }
    final route = _stackRoute;
    if (route?.isActive == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route!.isActive) {
          route.navigator?.removeRoute(
            route,
            _StackPreviewExitAction.invalidated,
          );
        }
      });
    }
    _prefetcher.dispose();
    if (_reportedBarVisible) {
      _reportedBarVisible = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        workSelectionBarDepth.value = math.max(
          0,
          workSelectionBarDepth.value - 1,
        );
      });
    }
    _clearAllFlights();
    _capsulePulse.dispose();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _clearAllFlights() {
    for (final flight in _activeFlights) {
      flight.controller.dispose();
    }
    _activeFlights.clear();
    _flyOverlay?.remove();
    _flyOverlay = null;
  }

  Rect? _captureCapsuleRect() {
    final render = _capsuleKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    final rect = render.localToGlobal(Offset.zero) & render.size;
    _lastKnownCapsuleRect = rect;
    return rect;
  }

  Rect _resolveFlightCapsuleRect() {
    final live = _captureCapsuleRect();
    if (live != null) return live;
    if (_lastKnownCapsuleRect != null) return _lastKnownCapsuleRect!;
    final media = MediaQuery.sizeOf(context);
    final viewPad = MediaQuery.viewPaddingOf(context);
    final barWidth = math.min(520.0, media.width - WowDesignTokens.space12 * 2);
    final barLeft = (media.width - barWidth) / 2;
    return Rect.fromCenter(
      center: Offset(
        barLeft + WowDesignTokens.space12 + 33.0,
        media.height - 10.0 - viewPad.bottom - widget.bottomInset - 32.0,
      ),
      width: 66.0,
      height: 48.0,
    );
  }

  void _launchCardFlight(SourceWork work, Rect cardRect, bool selected) {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final capsuleRect = _resolveFlightCapsuleRect();
    final visibleCount = math.min(3, math.max(1, _controller.count));
    final topSlot = capsuleSlotGeometry(visibleCount - 1, visibleCount);
    final capsuleCenter = capsuleRect.center + topSlot.offset;

    // Keep concurrent flights bounded so rapid dragging stays locked at 120Hz.
    while (_activeFlights.length >= 12) {
      final oldest = _activeFlights.removeAt(0);
      oldest.controller.dispose();
    }

    final flightController = AnimationController(
      vsync: this,
      duration: selected
          ? WowDesignTokens.sharedElementMotion
          : WowDesignTokens.imageMotion,
    );
    final flight = _LiveCardFlight(
      id: ++_nextFlightId,
      work: work,
      cardRect: cardRect,
      capsuleCenter: capsuleCenter,
      capsuleAngle: topSlot.angle,
      selected: selected,
      controller: flightController,
    );
    _activeFlights.add(flight);

    if (_flyOverlay == null) {
      _flyOverlay = OverlayEntry(
        builder: (_) => _LiveCardFlightLayer(
          registry: widget.registry,
          flights: _activeFlights,
        ),
      );
      overlay.insert(_flyOverlay!);
    } else {
      _flyOverlay!.markNeedsBuild();
    }

    flightController.forward().whenComplete(() {
      if (!mounted) return;
      final removed = _activeFlights.remove(flight);
      flight.controller.dispose();
      if (removed && selected) {
        _capsulePulse.forward(from: 0);
      }
      if (_activeFlights.isEmpty) {
        _flyOverlay?.remove();
        _flyOverlay = null;
      } else {
        _flyOverlay?.markNeedsBuild();
      }
    });
  }

  void _clearPrefetch() => _prefetcher.cancelAll();

  void _prefetch(SourceWork work, {required bool priority}) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    _prefetcher.request(
      work,
      context: context,
      cacheWidth: (work, page) => _deckCacheWidth(work, size, dpr, page),
      priority: priority,
    );
  }

  void _handlePointerUpOrCancel({bool cancelled = false}) {
    if (!_controller.isDragSelecting) return;
    final outcome = _controller.finishDragSelect();
    final work = outcome.singleWork;
    if (outcome.kind != WorkDragEndKind.singleQuickPreview || work == null) {
      return;
    }
    if (cancelled) {
      _controller.clear();
      return;
    }
    final origin =
        isRestrictedPreviewWork(widget.registry, _prefetcher.resolved(work))
        ? null
        : _controller.captureOrigin(work.ref);
    unawaited(
      _openStackPreview(
        singleQuickMode: true,
        originRect:
            origin?.bounds ??
            _controller.captureMediaRect(work.ref) ??
            outcome.singleRect,
        originCover: origin,
      ),
    );
  }

  Future<void> _openStackPreview({
    required bool singleQuickMode,
    Rect? originRect,
    GalleryPreviewOrigin? originCover,
  }) async {
    if (!mounted || !_controller.active || _controller.previewOpen) {
      originCover?.dispose();
      return;
    }
    final prefetcher = _prefetcher;
    final openedScope = widget.scopeKey;
    final settledOrigin = originRect ?? _captureCapsuleRect();
    final originViewport = MediaQuery.sizeOf(context);
    if (!singleQuickMode) {
      _controller.setCapsuleCardsHidden(true);
    }
    _controller.setPreviewOpen(true);
    final batchActions = _resolveBatchActions(context);
    final route = PageRouteBuilder<_StackPreviewExitAction>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) {
        if (!mounted || prefetcher.disposed) return const SizedBox.expand();
        return _SelectionStackPreviewOverlay(
          registry: prefetcher.registry,
          prefetcher: prefetcher,
          controller: _controller,
          originCover: originCover,
          singleQuickMode: singleQuickMode,
          initialIndex: singleQuickMode ? 0 : _controller.previewIndex,
          originRect: settledOrigin,
          originViewportSize: originViewport,
          targetCapsuleRect: _captureCapsuleRect,
          batchActions: batchActions,
          onBeginClose: () {
            if (!mounted) return;
            if (!singleQuickMode && _controller.active) {
              _controller.setCapsuleCardsHidden(true);
              _controller.setPreviewOpen(false);
            }
          },
        );
      },
    );
    _stackRoute = route;
    try {
      final result = await Navigator.of(
        context,
        rootNavigator: true,
      ).push(route);
      if (!mounted ||
          openedScope != widget.scopeKey ||
          prefetcher != _prefetcher) {
        return;
      }
      _controller.setCapsuleCardsHidden(false);
      if (result == _StackPreviewExitAction.invalidated) {
        _controller.clear();
      } else if (result == _StackPreviewExitAction.continueMultiSelect) {
        _controller.showCapsule();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _capsulePulse.forward(from: 0);
        });
      } else if (singleQuickMode &&
          result != _StackPreviewExitAction.keepSelection) {
        _controller.clear();
      } else if (!singleQuickMode && _controller.active) {
        _capsulePulse.forward(from: 0);
      }
    } finally {
      if (_stackRoute == route) _stackRoute = null;
      prefetcher.cancelAll();
      if (originCover != null) {
        unawaited(route.completed.then((_) => originCover.dispose()));
      }
      if (mounted &&
          openedScope == widget.scopeKey &&
          prefetcher == _prefetcher) {
        _controller.setCapsuleCardsHidden(false);
        _controller.setPreviewOpen(false);
      }
    }
  }

  List<WorkBatchAction> _resolveBatchActions(BuildContext context) {
    final selected = _controller.selectedWorks;
    final actions =
        widget.batchActionsBuilder?.call(context, selected) ??
        [
          WorkBatchAction(
            icon: Icons.favorite_outline_rounded,
            label: ht('hSelectionSaveToLibrary'),
            onPressed: _saveSelectedToLibrary,
          ),
        ];
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return actions;
    }
    final selection = selected
        .expand(
          (work) => WallpaperLocalMedia.deviceSelection(widget.registry, work),
        )
        .toList(growable: false);
    return [
      ...actions,
      if (selection.isNotEmpty)
        WorkBatchAction(
          icon: Icons.video_library_outlined,
          label: ht('hWallpaperQueue'),
          onPressed: (_) => WallpaperQueueScreen.open(
            context,
            selection,
            capsuleOrigin: _captureCapsuleRect(),
          ),
          openFromPreview: (current, origin) {
            final index = selection.indexWhere(
              (media) =>
                  workSelectionKey(media.work.ref) ==
                      workSelectionKey(current.ref) &&
                  media.ref.id == current.assets.firstOrNull?['id'],
            );
            if (index < 0) {
              origin?.dispose();
              return WallpaperQueueScreen.open(context, selection);
            }
            return WallpaperQueueScreen.open(context, [
              selection[index],
              for (var i = 0; i < selection.length; i++)
                if (i != index) selection[i],
            ], origin: origin);
          },
        ),
    ];
  }

  Future<void> _saveSelectedToLibrary(List<SourceWork> works) async {
    if (works.isEmpty) return;
    final store = ref.read(localFavoritesProvider).asData?.value;
    if (store == null) return;
    var saved = 0;
    for (final work in works) {
      final source = widget.registry.store.findOrNull(work.instanceId);
      if (source == null) continue;
      await store.add(work, source);
      saved++;
    }
    if (!mounted) return;
    showWowToast(context, ht('hSelectionSavedToLibraryCount', [saved]));
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return WorkSelectionScope(
      controller: _controller,
      child: WowCardSelectionDragRegion(
        active: () => _controller.isDragSelecting,
        onMove: _controller.updateDragSelect,
        onFinish: _handlePointerUpOrCancel,
        onCancel: () => _handlePointerUpOrCancel(cancelled: true),
        scrollController: widget.scrollController,
        child: Stack(
          children: [
            widget.child,
            ListenableBuilder(
              listenable: Listenable.merge([
                _controller,
                _controller.previewOpenNotifier,
                _controller.capsuleCardsHiddenNotifier,
                _controller.previewIndexNotifier,
              ]),
              builder: (context, _) {
                final visible = _controller.showSelectionBar;
                return Positioned(
                  left: WowDesignTokens.space12,
                  right: WowDesignTokens.space12,
                  bottom:
                      10 +
                      MediaQuery.viewPaddingOf(context).bottom +
                      widget.bottomInset,
                  child: IgnorePointer(
                    ignoring: !visible,
                    child: AnimatedSlide(
                      offset: visible ? Offset.zero : const Offset(0, 1.35),
                      duration: WowDesignTokens.standardMotion,
                      curve: WowDesignTokens.outQuintEnter,
                      child: AnimatedOpacity(
                        opacity: visible ? 1 : 0,
                        duration: WowDesignTokens.fastMotion,
                        // Keep the capsule's media mounted while the deck
                        // owns its visible cards.
                        child: _controller.shouldHideBottomNav
                            ? _FloatingSelectionBar(
                                registry: widget.registry,
                                controller: _controller,
                                capsuleKey: _capsuleKey,
                                capsulePulse: _capsulePulse,
                                allLoadedWorks: widget.allLoadedWorks,
                                actions: _resolveBatchActions(context),
                                onOpenStackPreview: () => _openStackPreview(
                                  singleQuickMode: false,
                                  originRect: _captureCapsuleRect(),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _FloatingSelectionBar extends StatelessWidget {
  const _FloatingSelectionBar({
    required this.registry,
    required this.controller,
    required this.capsuleKey,
    required this.capsulePulse,
    required this.actions,
    required this.onOpenStackPreview,
    this.allLoadedWorks,
  });

  final SourceRegistry registry;
  final WorkSelectionController controller;
  final GlobalKey capsuleKey;
  final Animation<double> capsulePulse;
  final List<WorkBatchAction> actions;
  final VoidCallback onOpenStackPreview;
  final List<SourceWork> Function()? allLoadedWorks;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedWorks;
    return WowSelectionBar(
      previewKey: const Key('selection_stack_capsule'),
      closeKey: const Key('selection_bar_close'),
      capsuleKey: capsuleKey,
      capsulePulse: capsulePulse,
      onOpenPreview: onOpenStackPreview,
      capsule: WowSelectionCards(
        count: selected.length,
        anchorIndex: controller.previewIndex,
        hideThumbnails: controller.capsuleCardsHidden,
        thumbnailBuilder: (_, index) => _WorkThumbImage(
          registry: registry,
          work: selected[index],
          fit: BoxFit.cover,
        ),
      ),
      actions: [
        for (final action in actions)
          WowSelectionAction(
            label: action.label,
            icon: action.icon,
            destructive: action.destructive,
            onPressed: () => action.onPressed(selected),
          ),
      ],
      onSelectAll: allLoadedWorks == null
          ? null
          : () => controller.selectAll(allLoadedWorks!()),
      onClear: controller.clear,
    );
  }
}

class _LiveCardFlight {
  const _LiveCardFlight({
    required this.id,
    required this.work,
    required this.cardRect,
    required this.capsuleCenter,
    required this.capsuleAngle,
    required this.selected,
    required this.controller,
  });

  final int id;
  final SourceWork work;
  final Rect cardRect;
  final Offset capsuleCenter;
  final double capsuleAngle;
  final bool selected;
  final AnimationController controller;
}

class _LiveCardFlightLayer extends StatelessWidget {
  const _LiveCardFlightLayer({required this.registry, required this.flights});

  final SourceRegistry registry;
  final List<_LiveCardFlight> flights;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return IgnorePointer(
      child: Stack(
        children: [
          for (final flight in flights)
            _LiveCardFlightSprite(
              key: ValueKey('card_flight_${flight.id}'),
              registry: registry,
              flight: flight,
              dpr: dpr,
            ),
        ],
      ),
    );
  }
}

class _LiveCardFlightSprite extends StatelessWidget {
  const _LiveCardFlightSprite({
    required this.registry,
    required this.flight,
    required this.dpr,
    super.key,
  });

  final SourceRegistry registry;
  final _LiveCardFlight flight;
  final double dpr;

  @override
  Widget build(BuildContext context) {
    final cardSize = Size(
      math.max(kCapsuleCardSize, flight.cardRect.width),
      math.max(kCapsuleCardSize, flight.cardRect.height),
    );
    final cacheW = (cardSize.width * dpr).round().clamp(120, 480);
    return WowSelectionCardFlight(
      cardRect: flight.cardRect,
      capsuleCenter: flight.capsuleCenter,
      capsuleAngle: flight.capsuleAngle,
      selected: flight.selected,
      controller: flight.controller,
      thumbnail: _WorkThumbImage(
        registry: registry,
        work: flight.work,
        fit: BoxFit.cover,
        cacheWidth: cacheW,
      ),
    );
  }
}

class _WorkThumbImage extends StatelessWidget {
  const _WorkThumbImage({
    required this.registry,
    required this.work,
    required this.fit,
    this.cacheWidth,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final BoxFit fit;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    if (isRestrictedPreviewWork(registry, work)) {
      return const Center(child: Icon(Icons.visibility_off_outlined));
    }
    final asset = work.assets.firstOrNull;
    if (asset == null) {
      return const Center(child: Icon(Icons.image_outlined, size: 32));
    }
    return SourceImage(
      registry: registry,
      ref: AssetRef(work.ref, '${asset['id'] ?? '0'}', quality: 'thumbnail'),
      asset: asset,
      fit: fit,
      cacheWidth: cacheWidth,
      loadingPlaceholder: const SizedBox.expand(),
      failure: const SizedBox.expand(),
    );
  }
}
