import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_containers.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_selection_bar.dart';

const double kCreatorCapsuleAvatarSize = 36.0;

/// Immutable creator descriptor used by [CreatorSelectionHost] for both plugin
/// creator lists (`GalleryCreatorCard`) and the host creator library.
@immutable
class SelectableCreator {
  const SelectableCreator({
    required this.key,
    required this.name,
    this.instanceId,
    this.creatorId,
    this.avatarUrl,
    this.avatarResource,
    this.subtitle,
    this.payload,
  });

  final String key;
  final String name;
  final String? instanceId;
  final String? creatorId;
  final String? avatarUrl;
  final Map<String, dynamic>? avatarResource;
  final String? subtitle;
  final Object? payload;

  bool get hasAvatarImage =>
      instanceId != null &&
      creatorId != null &&
      (avatarUrl != null && avatarUrl!.isNotEmpty ||
          avatarResource != null && avatarResource!.isNotEmpty);
}

/// Renders a creator's circular avatar using [SourceImage] when available, or
/// a clean tinted initial/person avatar fallback.
class SelectableCreatorAvatar extends StatelessWidget {
  const SelectableCreatorAvatar({
    required this.registry,
    required this.creator,
    this.size = 48,
    super.key,
  });

  final SourceRegistry registry;
  final SelectableCreator creator;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final trimmed = creator.name.trim();
    final initial = trimmed.isNotEmpty
        ? String.fromCharCode(trimmed.runes.first).toUpperCase()
        : null;

    Widget fallback() => DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        shape: BoxShape.circle,
      ),
      child: Center(
        child: initial != null
            ? Text(
                initial,
                style: TextStyle(
                  color: scheme.onPrimaryContainer,
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w700,
                ),
              )
            : Icon(
                Icons.person_outline_rounded,
                size: size * 0.52,
                color: scheme.onPrimaryContainer,
              ),
      ),
    );

    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: creator.hasAvatarImage
            ? SourceImage(
                registry: registry,
                ref: AssetRef(
                  CreatorRef(creator.instanceId!, creator.creatorId!),
                  'avatar',
                  quality: 'thumbnail',
                ),
                asset: {
                  'thumbnailUrl': creator.avatarUrl,
                  'thumbnailResource': creator.avatarResource,
                },
                fit: BoxFit.cover,
              )
            : fallback(),
      ),
    );
  }
}

class CreatorBatchAction {
  const CreatorBatchAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
    this.busy = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final FutureOr<void> Function(List<SelectableCreator> selected) onPressed;
  final bool destructive;
  final bool busy;
  final bool enabled;
}

class _RegisteredCreatorCard {
  _RegisteredCreatorCard({
    required this.creator,
    required this.context,
    this.avatarKey,
  });

  SelectableCreator creator;
  BuildContext context;
  GlobalKey? avatarKey;

  Rect? captureCardRect() {
    if (!context.mounted) return null;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }

  Rect? captureAvatarRect() {
    final avatarCtx = avatarKey?.currentContext;
    if (avatarCtx != null && avatarCtx.mounted) {
      final box = avatarCtx.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        return box.localToGlobal(Offset.zero) & box.size;
      }
    }
    final cardRect = captureCardRect();
    if (cardRect == null) return null;
    // Fallback to the leading avatar zone of the card.
    return Rect.fromCenter(
      center: Offset(cardRect.left + 36, cardRect.center.dy),
      width: 48,
      height: 48,
    );
  }
}

/// Controller for long-press drag-to-select & tap-to-toggle creator selection
/// with instant author-avatar fly-in / fly-out capsule animations.
class CreatorSelectionController extends ChangeNotifier {
  final Map<String, SelectableCreator> _selected = {};
  final Map<String, _RegisteredCreatorCard> _cards = {};
  final Set<String> _dragTouchedKeys = {};

  String? _scopeKey;
  bool _dragSelecting = false;
  bool _dragTargetValue = true;
  bool _running = false;
  bool _disposed = false;
  int _generation = 0;

  /// Optional eligibility check (e.g., already-imported creators in plugin lists).
  bool Function(SelectableCreator creator)? canSelectPredicate;

  /// Fires immediately whenever a creator is selected (`selected == true`) or
  /// deselected (`selected == false`) so [CreatorSelectionHost] launches a
  /// directional avatar fly-in or fly-out animation.
  void Function(SelectableCreator creator, Rect avatarRect, bool selected)?
  onSelectionFlight;

  bool get active => _selected.isNotEmpty;
  int get count => _selected.length;
  bool get isDragSelecting => _dragSelecting;
  bool get running => _running;
  int get revision => _generation;
  bool get showSelectionBar => _selected.isNotEmpty;

  List<SelectableCreator> get selectedCreators =>
      List.unmodifiable(_selected.values);

  bool isSelectedKey(String key) => _selected.containsKey(key);
  bool isSelected(SelectableCreator creator) =>
      _selected.containsKey(creator.key);

  bool canSelect(SelectableCreator creator) =>
      !_running && (canSelectPredicate?.call(creator) ?? true);

  void setRunning(bool value) {
    if (_running == value) return;
    _running = value;
    notifyListeners();
  }

  void syncScope(String scopeKey, {bool notify = true}) {
    if (_scopeKey == scopeKey) return;
    _scopeKey = scopeKey;
    if (_selected.isNotEmpty || _dragSelecting || _running) {
      reset(notify: notify);
    }
  }

  void reset({bool notify = true}) {
    ++_generation;
    final hadState = _selected.isNotEmpty || _dragSelecting || _running;
    _selected.clear();
    _dragSelecting = false;
    _running = false;
    _dragTouchedKeys.clear();
    if (notify && hadState && !_disposed) {
      notifyListeners();
    }
  }

  /// Drops selected items that are no longer available without notifying during
  /// build.
  void reconcileAvailable(Map<String, SelectableCreator> available) {
    if (_running) return;
    _selected.removeWhere((key, _) => !available.containsKey(key));
    for (final key in _selected.keys.toList()) {
      _selected[key] = available[key]!;
    }
  }

  void registerCard({
    required SelectableCreator creator,
    required BuildContext context,
    GlobalKey? avatarKey,
  }) {
    _cards[creator.key] = _RegisteredCreatorCard(
      creator: creator,
      context: context,
      avatarKey: avatarKey,
    );
    if (_selected.containsKey(creator.key)) {
      _selected[creator.key] = creator;
    }
  }

  void unregisterCard(String key, BuildContext context) {
    final existing = _cards[key];
    if (existing != null && identical(existing.context, context)) {
      _cards.remove(key);
    }
  }

  Rect? captureAvatarRect(String key) => _cards[key]?.captureAvatarRect();

  void _emitFlight(SelectableCreator creator, {required bool selected}) {
    final handler = onSelectionFlight;
    if (handler == null) return;
    final rect = captureAvatarRect(creator.key);
    if (rect != null) {
      handler(creator, rect, selected);
    }
  }

  bool toggle(SelectableCreator creator) {
    if (_running) return false;
    final alreadySelected = _selected.containsKey(creator.key);
    if (!alreadySelected && !canSelect(creator)) return false;
    final bool selected;
    if (alreadySelected) {
      _selected.remove(creator.key);
      selected = false;
    } else {
      _selected[creator.key] = creator;
      selected = true;
    }
    HapticFeedback.selectionClick();
    notifyListeners();
    _emitFlight(creator, selected: selected);
    return true;
  }

  /// Starts long-press drag selection on [creator].
  /// Immediately selects/deselects [creator] and flies its avatar into/out of
  /// the floating capsule.
  bool startDragSelect(SelectableCreator creator) {
    if (_running) return false;
    final wasSelected = _selected.containsKey(creator.key);
    if (!wasSelected && !canSelect(creator)) return false;
    _dragSelecting = true;
    _dragTargetValue = active ? !wasSelected : true;
    _dragTouchedKeys
      ..clear()
      ..add(creator.key);
    final changed = _applySelection(creator, _dragTargetValue);
    HapticFeedback.mediumImpact();
    notifyListeners();
    if (changed) {
      _emitFlight(creator, selected: _dragTargetValue);
    }
    return true;
  }

  void updateDragSelect(Offset globalPosition) {
    if (!_dragSelecting || _running) return;
    final hit = _hitTestCard(globalPosition);
    if (hit == null) return;
    final (hitKey, card) = hit;
    if (_dragTouchedKeys.contains(hitKey)) return;
    _dragTouchedKeys.add(hitKey);
    if (_dragTargetValue && !canSelect(card.creator)) return;
    final changed = _applySelection(card.creator, _dragTargetValue);
    if (!changed) return;
    HapticFeedback.selectionClick();
    notifyListeners();
    _emitFlight(card.creator, selected: _dragTargetValue);
  }

  void finishDragSelect() {
    if (!_dragSelecting) return;
    _dragSelecting = false;
    _dragTouchedKeys.clear();
  }

  void toggleSelectAll(Iterable<SelectableCreator> items) {
    if (_running) return;
    final eligible = items.where(canSelect).toList();
    if (eligible.isEmpty) return;
    final allSelected = eligible.every((c) => _selected.containsKey(c.key));
    if (allSelected) {
      final removed = eligible
          .where((c) => _selected.containsKey(c.key))
          .toList();
      for (final c in removed) {
        _selected.remove(c.key);
      }
      notifyListeners();
      for (final c in removed.take(6)) {
        _emitFlight(c, selected: false);
      }
      return;
    }
    final added = <SelectableCreator>[];
    for (final c in eligible) {
      if (!_selected.containsKey(c.key)) {
        _selected[c.key] = c;
        added.add(c);
      }
    }
    if (added.isNotEmpty) {
      HapticFeedback.selectionClick();
      notifyListeners();
      for (final c in added.take(6)) {
        _emitFlight(c, selected: true);
      }
    }
  }

  void removeKey(String key) {
    if (_running) return;
    final removed = _selected.remove(key);
    if (removed != null) {
      notifyListeners();
      _emitFlight(removed, selected: false);
    }
  }

  void clear() => reset(notify: true);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  bool _applySelection(SelectableCreator creator, bool value) {
    if (value) {
      if (_selected.containsKey(creator.key)) return false;
      _selected[creator.key] = creator;
      return true;
    }
    return _selected.remove(creator.key) != null;
  }

  (String, _RegisteredCreatorCard)? _hitTestCard(Offset globalPosition) {
    for (final entry in _cards.entries) {
      final rect = entry.value.captureCardRect();
      if (rect != null && rect.contains(globalPosition)) {
        return (entry.key, entry.value);
      }
    }
    return null;
  }
}

class CreatorSelectionScope
    extends InheritedNotifier<CreatorSelectionController> {
  const CreatorSelectionScope({
    required CreatorSelectionController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static CreatorSelectionController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<CreatorSelectionScope>()
      ?.notifier;

  static CreatorSelectionController? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CreatorSelectionScope>()?.notifier;
}

/// Wraps a creator row/card so long-press + drag-select + tap-to-toggle work
/// seamlessly and the creator's avatar rect is tracked for capsule flights.
class CreatorSelectionCardWrapper extends StatefulWidget {
  const CreatorSelectionCardWrapper({
    required this.creator,
    required this.child,
    this.avatarKey,
    this.borderRadius = 12,
    super.key,
  });

  final SelectableCreator creator;
  final Widget child;
  final GlobalKey? avatarKey;
  final double borderRadius;

  @override
  State<CreatorSelectionCardWrapper> createState() =>
      _CreatorSelectionCardWrapperState();
}

class _CreatorSelectionCardWrapperState
    extends State<CreatorSelectionCardWrapper> {
  CreatorSelectionController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = CreatorSelectionScope.maybeOf(context);
    if (!identical(_controller, next)) {
      _controller?.unregisterCard(widget.creator.key, context);
      _controller = next;
    }
    _controller?.registerCard(
      creator: widget.creator,
      context: context,
      avatarKey: widget.avatarKey,
    );
  }

  @override
  void didUpdateWidget(covariant CreatorSelectionCardWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.creator.key != widget.creator.key) {
      _controller?.unregisterCard(oldWidget.creator.key, context);
    }
    _controller?.registerCard(
      creator: widget.creator,
      context: context,
      avatarKey: widget.avatarKey,
    );
  }

  @override
  void dispose() {
    _controller?.unregisterCard(widget.creator.key, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    final selected = controller.isSelectedKey(widget.creator.key);
    final active = controller.active;
    final selectable = controller.canSelect(widget.creator);
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);

    return AnimatedScale(
      scale: selected && !reduced ? 0.985 : 1.0,
      duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
      curve: WowDesignTokens.outQuintEnter,
      child: Stack(
        children: [
          AnimatedOpacity(
            opacity: active && !selected && !selectable ? 0.55 : 1.0,
            duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
            child: widget.child,
          ),
          if (selected)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(widget.borderRadius),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.85),
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          if (active && (selected || selectable))
            Positioned(
              top: 10,
              right: 10,
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: reduced
                      ? Duration.zero
                      : WowDesignTokens.fastMotion,
                  curve: WowDesignTokens.outQuintEnter,
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.primary
                        : Colors.black.withValues(alpha: 0.28),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.92),
                      width: 1.5,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: scheme.onPrimary,
                        )
                      : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Hosts creator multi-selection with continuous drag-to-select, edge
/// auto-scroll, instant directional author-avatar fly-in / fly-out animations,
/// and a floating glass avatar capsule bar.
class CreatorSelectionHost extends StatefulWidget {
  const CreatorSelectionHost({
    required this.registry,
    required this.scopeKey,
    required this.child,
    required this.batchActionsBuilder,
    this.controller,
    this.scrollController,
    this.allLoadedCreators,
    this.canSelectPredicate,
    this.bottomInset = 0,
    super.key,
  });

  final SourceRegistry registry;
  final String scopeKey;
  final Widget child;
  final CreatorSelectionController? controller;
  final ScrollController? scrollController;
  final List<SelectableCreator> Function()? allLoadedCreators;
  final List<CreatorBatchAction> Function(
    BuildContext context,
    List<SelectableCreator> selected,
  )
  batchActionsBuilder;
  final bool Function(SelectableCreator creator)? canSelectPredicate;
  final double bottomInset;

  @override
  State<CreatorSelectionHost> createState() => _CreatorSelectionHostState();
}

class _CreatorSelectionHostState extends State<CreatorSelectionHost>
    with SingleTickerProviderStateMixin {
  late final CreatorSelectionController _controller;
  late final bool _ownsController;
  final GlobalKey _capsuleKey = GlobalKey();
  final GlobalKey _hostKey = GlobalKey();
  late final AnimationController _capsulePulse;

  Timer? _autoScrollTimer;
  double _autoScrollVelocity = 0;
  Offset? _lastPointerGlobal;
  bool _barRegistered = false;
  OverlayEntry? _flightOverlay;
  final List<_LiveAvatarFlight> _activeFlights = [];
  final ValueNotifier<int> _flightsTick = ValueNotifier<int>(0);
  int _nextFlightId = 0;
  Rect? _lastKnownCapsuleRect;

  void _syncSelectionBarDepth() {
    final wantsHidden = _controller.showSelectionBar;
    if (wantsHidden == _barRegistered) return;
    _barRegistered = wantsHidden;
    final delta = wantsHidden ? 1 : -1;
    workSelectionBarDepth.value = math.max(
      0,
      workSelectionBarDepth.value + delta,
    );
  }

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? CreatorSelectionController();
    _controller.canSelectPredicate = widget.canSelectPredicate;
    _controller.syncScope(widget.scopeKey, notify: false);
    _controller.addListener(_syncSelectionBarDepth);
    _controller.onSelectionFlight = _launchAvatarFlight;
    _capsulePulse = AnimationController(
      vsync: this,
      duration: WowDesignTokens.standardReverseMotion,
    );
    _syncSelectionBarDepth();
  }

  @override
  void didUpdateWidget(covariant CreatorSelectionHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.canSelectPredicate = widget.canSelectPredicate;
    if (oldWidget.scopeKey != widget.scopeKey) {
      final hadActive = _controller.active || _controller.running;
      _controller.syncScope(widget.scopeKey, notify: false);
      if (hadActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncSelectionBarDepth();
        });
      }
    }
  }

  @override
  void dispose() {
    if (_barRegistered) {
      _barRegistered = false;
      workSelectionBarDepth.value = math.max(
        0,
        workSelectionBarDepth.value - 1,
      );
    }
    _controller.removeListener(_syncSelectionBarDepth);
    if (identical(_controller.onSelectionFlight, _launchAvatarFlight)) {
      _controller.onSelectionFlight = null;
    }
    _autoScrollTimer?.cancel();
    _flightOverlay?.remove();
    _flightOverlay = null;
    _activeFlights.clear();
    _flightsTick.dispose();
    _capsulePulse.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Rect _fallbackCapsuleRect() {
    final screen = MediaQuery.sizeOf(context);
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    final barLeft = math.max(WowDesignTokens.space12, (screen.width - 520) / 2);
    final barBottom = screen.height - (10 + bottomPad + widget.bottomInset);
    return Rect.fromCenter(
      center: Offset(barLeft + WowDesignTokens.space12 + 34, barBottom - 32),
      width: 68,
      height: 48,
    );
  }

  Rect _captureCapsuleRect() {
    final ctx = _capsuleKey.currentContext;
    if (ctx != null && ctx.mounted) {
      final box = ctx.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        final rect = box.localToGlobal(Offset.zero) & box.size;
        _lastKnownCapsuleRect = rect;
        return rect;
      }
    }
    return _lastKnownCapsuleRect ?? _fallbackCapsuleRect();
  }

  void _launchAvatarFlight(
    SelectableCreator creator,
    Rect avatarRect,
    bool selected,
  ) {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      if (selected) _capsulePulse.forward(from: 0);
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final capsuleRect = _captureCapsuleRect();
    final flight = _LiveAvatarFlight(
      id: ++_nextFlightId,
      creator: creator,
      avatarRect: avatarRect,
      capsuleRect: capsuleRect,
      flyingIn: selected,
    );
    if (_activeFlights.length >= 12) {
      _activeFlights.removeAt(0);
    }
    _activeFlights.add(flight);
    if (_flightOverlay == null) {
      _flightOverlay = OverlayEntry(
        builder: (_) => _LiveAvatarFlightLayer(
          registry: widget.registry,
          flights: _activeFlights,
          flightsTick: _flightsTick,
          onFlightFinished: _handleFlightFinished,
        ),
      );
      overlay.insert(_flightOverlay!);
    }
    _flightsTick.value++;
  }

  void _handleFlightFinished(int id, bool flyingIn) {
    _activeFlights.removeWhere((f) => f.id == id);
    if (mounted && flyingIn && _controller.showSelectionBar) {
      _capsulePulse.forward(from: 0);
    }
    if (_activeFlights.isEmpty) {
      _flightOverlay?.remove();
      _flightOverlay = null;
    } else {
      _flightsTick.value++;
    }
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollVelocity = 0;
  }

  void _updateAutoScroll(Offset globalPosition) {
    final sc = widget.scrollController;
    if (sc == null || !sc.hasClients) {
      _stopAutoScroll();
      return;
    }
    final hostBox = _hostKey.currentContext?.findRenderObject();
    if (hostBox is! RenderBox || !hostBox.hasSize) return;
    final local = hostBox.globalToLocal(globalPosition);
    final h = hostBox.size.height;
    const edgeZone = 76.0;
    const maxStep = 14.0;

    if (local.dy < edgeZone) {
      final ratio = ((edgeZone - local.dy) / edgeZone).clamp(0.0, 1.0);
      _autoScrollVelocity = -maxStep * (0.25 + 0.75 * ratio * ratio);
    } else if (local.dy > h - edgeZone) {
      final ratio = ((local.dy - (h - edgeZone)) / edgeZone).clamp(0.0, 1.0);
      _autoScrollVelocity = maxStep * (0.25 + 0.75 * ratio * ratio);
    } else {
      _stopAutoScroll();
      return;
    }

    _autoScrollTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !_controller.isDragSelecting) {
        _stopAutoScroll();
        return;
      }
      final controller = widget.scrollController;
      if (controller == null || !controller.hasClients) {
        _stopAutoScroll();
        return;
      }
      final pos = controller.position;
      final next = (pos.pixels + _autoScrollVelocity).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((next - pos.pixels).abs() > 0.1) {
        controller.jumpTo(next);
        final last = _lastPointerGlobal;
        if (last != null) {
          _controller.updateDragSelect(last);
        }
      }
    });
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_controller.isDragSelecting) return;
    _lastPointerGlobal = event.position;
    _controller.updateDragSelect(event.position);
    _updateAutoScroll(event.position);
  }

  void _handlePointerUpOrCancel() {
    _stopAutoScroll();
    _lastPointerGlobal = null;
    if (_controller.isDragSelecting) {
      _controller.finishDragSelect();
    }
  }

  Future<void> _openSelectedSheet() async {
    if (!mounted || !_controller.active) return;
    await showWowFormSheet<void>(
      context: context,
      builder: (sheetCtx) => ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final items = _controller.selectedCreators;
          if (items.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (sheetCtx.mounted && Navigator.of(sheetCtx).canPop()) {
                Navigator.of(sheetCtx).pop();
              }
            });
            return const SizedBox.shrink();
          }
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.62,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            ht('hSelectedCreatorCount', [items.length]),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        TextButton(
                          onPressed: _controller.running
                              ? null
                              : () {
                                  _controller.clear();
                                  Navigator.of(sheetCtx).pop();
                                },
                          child: Text(ht('hLibraryClearSelection')),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final creator = items[index];
                        return ListTile(
                          leading: SelectableCreatorAvatar(
                            registry: widget.registry,
                            creator: creator,
                            size: 40,
                          ),
                          title: Text(
                            creator.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: creator.subtitle == null
                              ? null
                              : Text(
                                  creator.subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing: IconButton(
                            tooltip: ht('hClose222'),
                            onPressed: _controller.running
                                ? null
                                : () => _controller.removeKey(creator.key),
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                        );
                      },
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
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return CreatorSelectionScope(
      controller: _controller,
      child: KeyedSubtree(
        key: _hostKey,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerMove: _handlePointerMove,
          onPointerUp: (_) => _handlePointerUpOrCancel(),
          onPointerCancel: (_) => _handlePointerUpOrCancel(),
          child: Stack(
            children: [
              widget.child,
              ListenableBuilder(
                listenable: _controller,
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
                          child: visible
                              ? _FloatingCreatorSelectionBar(
                                  registry: widget.registry,
                                  controller: _controller,
                                  capsuleKey: _capsuleKey,
                                  capsulePulse: _capsulePulse,
                                  allLoadedCreators: widget.allLoadedCreators,
                                  actions: widget.batchActionsBuilder(
                                    context,
                                    _controller.selectedCreators,
                                  ),
                                  onOpenPreview: _openSelectedSheet,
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
      ),
    );
  }
}

class _FloatingCreatorSelectionBar extends StatelessWidget {
  const _FloatingCreatorSelectionBar({
    required this.registry,
    required this.controller,
    required this.capsuleKey,
    required this.capsulePulse,
    required this.actions,
    required this.onOpenPreview,
    this.allLoadedCreators,
  });

  final SourceRegistry registry;
  final CreatorSelectionController controller;
  final GlobalKey capsuleKey;
  final Animation<double> capsulePulse;
  final List<CreatorBatchAction> actions;
  final VoidCallback onOpenPreview;
  final List<SelectableCreator> Function()? allLoadedCreators;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedCreators;
    return WowSelectionBar(
      previewKey: const Key('creator_selection_avatar_capsule'),
      previewLabel: ht('hSelectedCreatorCount', [selected.length]),
      closeKey: const Key('creator_selection_bar_close'),
      capsuleKey: capsuleKey,
      capsulePulse: capsulePulse,
      capsule: _CreatorAvatarCapsule(registry: registry, creators: selected),
      onOpenPreview: onOpenPreview,
      actions: [
        for (final action in actions)
          WowSelectionAction(
            label: action.label,
            icon: action.icon,
            busy: action.busy,
            destructive: action.destructive,
            onPressed: action.enabled && !action.busy && !controller.running
                ? () => action.onPressed(selected)
                : null,
          ),
      ],
      selectAllTooltip: ht('hSelectLoadedCreators'),
      onSelectAll: allLoadedCreators == null || controller.running
          ? null
          : () => controller.toggleSelectAll(allLoadedCreators!()),
      onClear: controller.running ? null : controller.clear,
    );
  }
}

class _CreatorAvatarCapsule extends StatelessWidget {
  const _CreatorAvatarCapsule({required this.registry, required this.creators});

  final SourceRegistry registry;
  final List<SelectableCreator> creators;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final start = math.max(0, creators.length - 3);
    final visible = creators.sublist(start);

    // Subtle fanned offsets for up to 3 stacked circular author avatars.
    final offsets = switch (visible.length) {
      1 => const [Offset.zero],
      2 => const [Offset(-9, 1), Offset(9, -1)],
      _ => const [Offset(-14, 2), Offset(0, -1), Offset(14, 1)],
    };

    return SizedBox(
      width: 68,
      height: 48,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          for (var i = 0; i < visible.length; i++)
            Transform.translate(
              offset: offsets[i],
              child: Container(
                width: kCreatorCapsuleAvatarSize,
                height: kCreatorCapsuleAvatarSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: scheme.surface.withValues(alpha: 0.96),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.26),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: SelectableCreatorAvatar(
                  registry: registry,
                  creator: visible[i],
                  size: kCreatorCapsuleAvatarSize - 4,
                ),
              ),
            ),
          Positioned(
            right: -2,
            top: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
                border: Border.all(color: scheme.surface, width: 1.5),
              ),
              child: Text(
                '${creators.length}',
                style: TextStyle(
                  color: scheme.onPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveAvatarFlight {
  const _LiveAvatarFlight({
    required this.id,
    required this.creator,
    required this.avatarRect,
    required this.capsuleRect,
    required this.flyingIn,
  });

  final int id;
  final SelectableCreator creator;
  final Rect avatarRect;
  final Rect capsuleRect;
  final bool flyingIn;
}

class _LiveAvatarFlightLayer extends StatelessWidget {
  const _LiveAvatarFlightLayer({
    required this.registry,
    required this.flights,
    required this.flightsTick,
    required this.onFlightFinished,
  });

  final SourceRegistry registry;
  final List<_LiveAvatarFlight> flights;
  final ValueNotifier<int> flightsTick;
  final void Function(int id, bool flyingIn) onFlightFinished;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<int>(
        valueListenable: flightsTick,
        builder: (context, _, __) => Stack(
          clipBehavior: Clip.none,
          children: [
            for (final flight in flights)
              _LiveAvatarFlightSprite(
                key: ValueKey(flight.id),
                registry: registry,
                flight: flight,
                onFinished: () => onFlightFinished(flight.id, flight.flyingIn),
              ),
          ],
        ),
      ),
    );
  }
}

class _LiveAvatarFlightSprite extends StatefulWidget {
  const _LiveAvatarFlightSprite({
    required this.registry,
    required this.flight,
    required this.onFinished,
    super.key,
  });

  final SourceRegistry registry;
  final _LiveAvatarFlight flight;
  final VoidCallback onFinished;

  @override
  State<_LiveAvatarFlightSprite> createState() =>
      _LiveAvatarFlightSpriteState();
}

class _LiveAvatarFlightSpriteState extends State<_LiveAvatarFlightSprite>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final Offset _startCenter;
  late final Offset _endCenter;
  late final Offset _arcControl;
  late final double _baseSize;
  late final double _startScale;
  late final double _endScale;
  late final double _travelRotation;

  @override
  void initState() {
    super.initState();
    final f = widget.flight;
    final avatarCenter = f.avatarRect.center;
    final capsuleCenter = f.capsuleRect.center;
    _startCenter = f.flyingIn ? avatarCenter : capsuleCenter;
    _endCenter = f.flyingIn ? capsuleCenter : avatarCenter;
    _baseSize = math.max(
      f.avatarRect.shortestSide.clamp(36.0, 64.0),
      kCreatorCapsuleAvatarSize,
    );
    final capsuleScale = kCreatorCapsuleAvatarSize / _baseSize;
    _startScale = f.flyingIn ? 1.0 : capsuleScale;
    _endScale = f.flyingIn ? capsuleScale : 1.0;

    // Direction & arc determined by the author avatar's position relative to
    // the floating capsule.
    final delta = avatarCenter - capsuleCenter;
    final lateralSign = delta.dx.abs() < 8.0
        ? (f.id.isEven ? 1.0 : -1.0)
        : (delta.dx > 0 ? 1.0 : -1.0);
    final lateralSpread = math.min(delta.dx.abs() * 0.24, 52.0) + 14.0;
    final verticalLift = f.flyingIn ? -44.0 : -28.0;
    final mid = Offset.lerp(_startCenter, _endCenter, 0.5)!;
    _arcControl = mid + Offset(lateralSign * lateralSpread, verticalLift);
    _travelRotation = -lateralSign * 0.08 * (f.flyingIn ? 1.0 : -1.0);

    _anim = AnimationController(
      vsync: this,
      duration: f.flyingIn
          ? WowDesignTokens.sharedElementMotion
          : WowDesignTokens.standardMotion,
    );
    _anim.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onFinished();
      }
    });
    _anim.forward();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final avatarWidget = RepaintBoundary(
      child: Container(
        width: _baseSize,
        height: _baseSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: scheme.surface.withValues(alpha: 0.95),
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: SelectableCreatorAvatar(
          registry: widget.registry,
          creator: widget.flight.creator,
          size: _baseSize - 4,
        ),
      ),
    );

    return AnimatedBuilder(
      animation: _anim,
      child: avatarWidget,
      builder: (context, child) {
        final t = WowDesignTokens.outQuintEnter.transform(_anim.value);
        final oneMinusT = 1.0 - t;
        final center = Offset(
          oneMinusT * oneMinusT * _startCenter.dx +
              2.0 * oneMinusT * t * _arcControl.dx +
              t * t * _endCenter.dx,
          oneMinusT * oneMinusT * _startCenter.dy +
              2.0 * oneMinusT * t * _arcControl.dy +
              t * t * _endCenter.dy,
        );
        final bell = math.sin(t * math.pi);
        final scale = lerpDouble(_startScale, _endScale, t)! + bell * 0.07;
        final angle = _travelRotation * bell;

        return Positioned(
          left: center.dx - _baseSize / 2,
          top: center.dy - _baseSize / 2,
          width: _baseSize,
          height: _baseSize,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..rotateZ(angle)
              ..scaleByDouble(scale, scale, 1.0, 1.0),
            child: child,
          ),
        );
      },
    );
  }
}
