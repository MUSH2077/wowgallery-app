import '../../core/haptics.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/network/system_proxy.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';
import 'gallery_actions.dart';
import 'source_branding.dart';
import 'source_widgets.dart';

/// Capability-driven horizontal icon action bar with optimistic confirmed-write
/// feedback, rollback on failure/unconfirmed state, and optional long-press
/// combo charging animation (e.g. hold Like to trigger a multi-action combo).
class GalleryActionBar extends StatefulWidget {
  const GalleryActionBar({
    required this.registry,
    required this.reference,
    required this.actions,
    this.entity = const {},
    this.onActionCompleted,
    this.vertical = false,
    this.embedded = false,
    super.key,
  });

  final SourceRegistry registry;
  final WorkRef reference;
  final List<Map<String, dynamic>> actions;
  final Map<String, dynamic> entity;
  final VoidCallback? onActionCompleted;
  final bool vertical;
  final bool embedded;

  @override
  State<GalleryActionBar> createState() => GalleryActionBarState();
}

class GalleryActionBarState extends State<GalleryActionBar>
    with TickerProviderStateMixin {
  final _confirmedActive = <String, bool>{};
  final _optimisticActive = <String, bool>{};
  final _optimisticCountDelta = <String, int>{};
  final _inFlight = <String>{};
  final _bouncingIds = <String>{};

  late int _account;
  late String _session;
  late String _proxy;

  late final AnimationController _chargeController;
  late final AnimationController _burstController;
  late final AnimationController _tapBounceController;

  String? _chargingComboActionId;
  Set<String> _chargingTargetIds = const {};
  Set<String> _burstTargetIds = const {};
  bool _midHapticFired = false;

  bool get _isCurrent =>
      mounted &&
      _account == widget.registry.accountVersion(widget.reference.instanceId) &&
      _session ==
          widget.registry.browseSessionContext(widget.reference.instanceId) &&
      _proxy == SystemProxyManager.instance.contextKey;

  @override
  void initState() {
    super.initState();
    _syncContext();
    _chargeController =
        AnimationController(vsync: this, duration: WowDesignTokens.chargeHold)
          ..addListener(_onChargeTick)
          ..addStatusListener(_onChargeStatus);
    _burstController =
        AnimationController(vsync: this, duration: WowDesignTokens.layoutMotion)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed && mounted) {
              setState(() => _burstTargetIds = const {});
            }
          });
    _tapBounceController =
        AnimationController(
          vsync: this,
          duration: WowDesignTokens.standardReverseMotion,
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _bouncingIds.clear());
          }
        });
    widget.registry.gallery.addListener(_onGalleryChanged);
  }

  void _syncContext() {
    _account = widget.registry.accountVersion(widget.reference.instanceId);
    _session = widget.registry.browseSessionContext(
      widget.reference.instanceId,
    );
    _proxy = SystemProxyManager.instance.contextKey;
  }

  void _onGalleryChanged() {
    if (!mounted) return;
    if (!_isCurrent) {
      _resetState();
      _syncContext();
      setState(() {});
    }
  }

  void _resetState() {
    _confirmedActive.clear();
    _optimisticActive.clear();
    _optimisticCountDelta.clear();
    _inFlight.clear();
    _bouncingIds.clear();
    _chargingComboActionId = null;
    _chargingTargetIds = const {};
    _burstTargetIds = const {};
    _chargeController.value = 0;
    _burstController.value = 0;
  }

  @override
  void didUpdateWidget(GalleryActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reference != widget.reference) {
      _resetState();
      _syncContext();
    }
  }

  @override
  void dispose() {
    widget.registry.gallery.removeListener(_onGalleryChanged);
    _chargeController.dispose();
    _burstController.dispose();
    _tapBounceController.dispose();
    super.dispose();
  }

  Map<String, dynamic>? _findAction(String id) {
    for (final action in widget.actions) {
      if ('${action['id']}' == id) return action;
    }
    return null;
  }

  bool _isActive(Map<String, dynamic> action) {
    final id = '${action['id']}';
    if (_optimisticActive.containsKey(id)) return _optimisticActive[id]!;
    if (_confirmedActive.containsKey(id)) return _confirmedActive[id]!;
    final stateKey = action['stateKey'];
    if (stateKey is String && widget.entity[stateKey] is bool) {
      return widget.entity[stateKey] == true;
    }
    return false;
  }

  int? _statCount(Map<String, dynamic> action) {
    final countKey = action['countKey'];
    if (countKey is! String) return null;
    final stats = jsonMap(widget.entity['stats']);
    final raw = stats[countKey];
    if (raw is! num) return null;
    final delta = _optimisticCountDelta['${action['id']}'] ?? 0;
    return math.max(0, raw.toInt() + delta);
  }

  void _triggerTapBounce(String id) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _bouncingIds
      ..clear()
      ..add(id);
    unawaited(_tapBounceController.forward(from: 0));
  }

  void _triggerComboBurst(Set<String> ids) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    setState(() => _burstTargetIds = ids);
    unawaited(_burstController.forward(from: 0));
  }

  void _startCharge(Map<String, dynamic> triggerAction) {
    final comboId = triggerAction['longPressAction'];
    if (comboId is! String) return;
    final comboAction = _findAction(comboId);
    if (comboAction == null || _inFlight.contains(comboId)) return;
    final targets = <String>{
      for (final raw in (triggerAction['comboActionIds'] as List? ?? const []))
        if (raw is String) raw,
      '${triggerAction['id']}',
      comboId,
    };
    _chargingComboActionId = comboId;
    _chargingTargetIds = targets;
    _midHapticFired = false;
    unawaited(WowHaptics.selectionClick());
    if (MediaQuery.disableAnimationsOf(context)) {
      _chargeController.value = 1;
      unawaited(_executeCombo(comboAction, targets));
    } else {
      unawaited(_chargeController.forward(from: 0));
    }
  }

  void _cancelCharge() {
    if (_chargingComboActionId == null) return;
    if (_chargeController.status != AnimationStatus.completed) {
      _chargingComboActionId = null;
      unawaited(_chargeController.reverse());
    }
  }

  void _onChargeTick() {
    if (!mounted) return;
    if (!_midHapticFired && _chargeController.value >= 0.5) {
      _midHapticFired = true;
      unawaited(WowHaptics.lightImpact());
    }
    if (_chargeController.value == 0 && _chargingComboActionId == null) {
      setState(() => _chargingTargetIds = const {});
    }
  }

  void _onChargeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    final comboId = _chargingComboActionId;
    final targets = Set<String>.of(_chargingTargetIds);
    _chargingComboActionId = null;
    _chargeController.value = 0;
    setState(() => _chargingTargetIds = const {});
    if (comboId == null) return;
    final comboAction = _findAction(comboId);
    if (comboAction == null) return;
    unawaited(WowHaptics.mediumImpact());
    unawaited(_executeCombo(comboAction, targets));
  }

  Future<void> _executeCombo(
    Map<String, dynamic> comboAction,
    Set<String> targetIds,
  ) async {
    final comboId = '${comboAction['id']}';
    if (!_inFlight.add(comboId)) return;
    final account = _account;
    final session = _session;
    final proxy = _proxy;
    bool stillCurrent() =>
        mounted &&
        account ==
            widget.registry.accountVersion(widget.reference.instanceId) &&
        session ==
            widget.registry.browseSessionContext(widget.reference.instanceId) &&
        proxy == SystemProxyManager.instance.contextKey;

    if (comboAction['confirmedWrite'] == true) {
      final pending = await widget.registry.pendingForm(
        widget.reference.instanceId,
        widget.reference.id,
        comboAction,
      );
      if (!stillCurrent()) {
        _inFlight.remove(comboId);
        return;
      }
      if (pending != null) {
        _inFlight.remove(comboId);
        await _openFormSheet(comboAction);
        return;
      }
    }

    final previousOptimistic = <String, bool?>{
      for (final id in targetIds) id: _optimisticActive[id],
    };
    final previousDeltas = <String, int?>{
      for (final id in targetIds) id: _optimisticCountDelta[id],
    };

    setState(() {
      for (final id in targetIds) {
        final action = _findAction(id);
        final wasActive = action != null && _isActive(action);
        _optimisticActive[id] = true;
        if (!wasActive) {
          _optimisticCountDelta[id] = (_optimisticCountDelta[id] ?? 0) + 1;
        }
      }
    });
    _triggerComboBurst(targetIds);

    try {
      final readOp = comboAction['read'];
      final before = readOp is String
          ? await widget.registry.call(widget.reference.instanceId, readOp, {
              ...jsonMap(comboAction['parameters']),
              'id': widget.reference.id,
            })
          : <String, dynamic>{};
      if (!stillCurrent()) return;
      final result = await widget.registry.call(
        widget.reference.instanceId,
        SourceActionBinding(comboAction).operation!,
        {
          ...jsonMap(comboAction['defaults']),
          ...before,
          ...jsonMap(comboAction['parameters']),
          'confirm': true,
          'id': widget.reference.id,
        },
      );
      if (!stillCurrent()) return;
      if (comboAction['confirmedWrite'] == true &&
          result['confirmed'] != true) {
        throw widget.registry.responseError(
          widget.reference.instanceId,
          result,
          ht('rExtraResultNeedsVerificationCheckTheOriginalSite21'),
          code: 'pending_write',
        );
      }
      setState(() {
        for (final id in targetIds) {
          _optimisticActive.remove(id);
          _confirmedActive[id] = true;
        }
      });
      widget.onActionCompleted?.call();
    } catch (error) {
      if (!stillCurrent()) return;
      setState(() {
        for (final id in targetIds) {
          final prevOpt = previousOptimistic[id];
          if (prevOpt == null) {
            _optimisticActive.remove(id);
          } else {
            _optimisticActive[id] = prevOpt;
          }
          final prevDelta = previousDeltas[id];
          if (prevDelta == null) {
            _optimisticCountDelta.remove(id);
          } else {
            _optimisticCountDelta[id] = prevDelta;
          }
        }
      });
      await _showFailureToast(comboAction, error);
    } finally {
      if (mounted && account == _account) {
        setState(() => _inFlight.remove(comboId));
      } else {
        _inFlight.remove(comboId);
      }
    }
  }

  Future<void> _executeOptimisticToggle(
    Map<String, dynamic> action, {
    bool positiveOnly = false,
  }) async {
    final id = '${action['id']}';
    if (!_inFlight.add(id)) return;
    final account = _account;
    final session = _session;
    final proxy = _proxy;
    final reference = widget.reference;
    final registry = widget.registry;
    bool stillCurrent() =>
        mounted &&
        identical(registry, widget.registry) &&
        reference.id == widget.reference.id &&
        reference.instanceId == widget.reference.instanceId &&
        account ==
            widget.registry.accountVersion(widget.reference.instanceId) &&
        session ==
            widget.registry.browseSessionContext(widget.reference.instanceId) &&
        proxy == SystemProxyManager.instance.contextKey;

    final currentActive = _isActive(action);
    final desired = !currentActive;
    final previousDelta = _optimisticCountDelta[id];

    unawaited(WowHaptics.lightImpact());
    setState(() {
      _optimisticActive[id] = desired;
      _optimisticCountDelta[id] = (previousDelta ?? 0) + (desired ? 1 : -1);
    });
    _triggerTapBounce(id);

    if (action['confirmedWrite'] == true) {
      final pending = await widget.registry.pendingForm(
        widget.reference.instanceId,
        widget.reference.id,
        action,
      );
      if (!stillCurrent()) {
        _inFlight.remove(id);
        return;
      }
      if (pending != null) {
        setState(() {
          _optimisticActive.remove(id);
          if (previousDelta == null) {
            _optimisticCountDelta.remove(id);
          } else {
            _optimisticCountDelta[id] = previousDelta;
          }
          _inFlight.remove(id);
        });
        await _openFormSheet(action);
        return;
      }
    }

    try {
      final readOp = action['read'];
      final before = readOp is String
          ? await widget.registry.call(widget.reference.instanceId, readOp, {
              ...jsonMap(action['parameters']),
              'id': widget.reference.id,
            })
          : <String, dynamic>{};
      if (!stillCurrent()) return;
      if (positiveOnly &&
          (before['value'] == true || before[action['stateKey']] == true)) {
        setState(() {
          _confirmedActive[id] = true;
          _optimisticActive.remove(id);
          if (previousDelta == null) {
            _optimisticCountDelta.remove(id);
          } else {
            _optimisticCountDelta[id] = previousDelta;
          }
        });
        return;
      }
      if (positiveOnly &&
          before['value'] != false &&
          before[action['stateKey']] != false) {
        throw const FormatException('未能确认点赞状态');
      }
      final result = await widget.registry.call(
        widget.reference.instanceId,
        SourceActionBinding(action).operation!,
        {
          ...jsonMap(action['defaults']),
          ...before,
          ...jsonMap(action['parameters']),
          'value': desired,
          'id': widget.reference.id,
          if (positiveOnly) ...{'id': reference.id, 'value': true},
        },
      );
      if (!stillCurrent()) return;
      if (action['confirmedWrite'] == true && result['confirmed'] != true) {
        throw widget.registry.responseError(
          widget.reference.instanceId,
          result,
          ht('rExtraResultNeedsVerificationCheckTheOriginalSite21'),
          code: 'pending_write',
        );
      }
      setState(() {
        _optimisticActive.remove(id);
        _confirmedActive[id] = desired;
      });
      widget.onActionCompleted?.call();
    } catch (error) {
      if (!stillCurrent()) return;
      setState(() {
        _optimisticActive.remove(id);
        if (previousDelta == null) {
          _optimisticCountDelta.remove(id);
        } else {
          _optimisticCountDelta[id] = previousDelta;
        }
      });
      await _showFailureToast(action, error);
    } finally {
      if (mounted && account == _account) {
        setState(() => _inFlight.remove(id));
      } else {
        _inFlight.remove(id);
      }
    }
  }

  Future<void> _openFormSheet(Map<String, dynamic> action) async {
    final id = '${action['id']}';
    final saved = await showGalleryAction(
      context,
      widget.registry,
      widget.reference,
      action,
      entity: widget.entity,
    );
    if (saved && mounted && _isCurrent) {
      setState(() => _confirmedActive[id] = true);
      _triggerTapBounce(id);
      widget.onActionCompleted?.call();
    }
  }

  Future<void> _showFailureToast(
    Map<String, dynamic> action,
    Object error,
  ) async {
    if (!mounted) return;
    Map<String, dynamic>? pending;
    if (action['confirmedWrite'] == true) {
      try {
        pending = await widget.registry.pendingForm(
          widget.reference.instanceId,
          widget.reference.id,
          action,
        );
      } catch (_) {}
    }
    if (!mounted || !_isCurrent) return;
    showWowToast(
      context,
      sourceError(error),
      tone: WowToastTone.error,
      actionLabel: pending == null ? null : hostLabel('核对'),
      onAction: pending == null
          ? null
          : () => unawaited(_openFormSheet(action)),
    );
  }

  /// A gesture can only request a positive, unambiguous like. The regular
  /// button retains its explicit toggle and confirmation semantics.
  void likeOnce() {
    if (!_isCurrent) return;
    final likes = widget.actions.where(
      (action) => action['icon'] == 'thumbUp' && action['mode'] == 'toggle',
    );
    if (likes.length != 1) return;
    final action = likes.single;
    if (action['read'] is! String ||
        _isActive(action) ||
        _inFlight.contains('${action['id']}')) {
      return;
    }
    unawaited(_executeOptimisticToggle(action, positiveOnly: true));
  }

  void _onActionTap(Map<String, dynamic> action) {
    final id = '${action['id']}';
    final mode = action['mode'];
    if (mode == 'toggle') {
      unawaited(_executeOptimisticToggle(action));
      return;
    }
    if (mode == 'combo') {
      final targets = <String>{
        for (final raw in (action['comboActionIds'] as List? ?? const []))
          if (raw is String) raw,
        id,
      };
      unawaited(WowHaptics.mediumImpact());
      unawaited(_executeCombo(action, targets));
      return;
    }
    unawaited(_openFormSheet(action));
  }

  IconData _resolveIcon(String? name, {required bool active}) => switch (name) {
    'thumbUp' => active ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
    'coin' =>
      active ? Icons.monetization_on_rounded : Icons.monetization_on_outlined,
    'star' ||
    'favorite' => active ? Icons.star_rounded : Icons.star_border_rounded,
    'triple' => active ? Icons.bolt_rounded : Icons.bolt_outlined,
    'watchLater' =>
      active ? Icons.watch_later_rounded : Icons.watch_later_outlined,
    'bookmark' =>
      active ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
    _ => active ? Icons.check_circle_rounded : Icons.touch_app_outlined,
  };

  @override
  Widget build(BuildContext context) {
    if (widget.actions.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (widget.vertical) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in widget.actions)
            if (const {
              'thumbUp',
              'star',
              'favorite',
              'bookmark',
            }.contains(action['icon']))
              IconButton(
                tooltip: '${action['label'] ?? action['id']}',
                onPressed: !_isCurrent || _inFlight.contains('${action['id']}')
                    ? null
                    : () => _onActionTap(action),
                color: _isActive(action) ? scheme.primary : Colors.white,
                icon: Icon(
                  _resolveIcon(
                    action['icon'] as String?,
                    active: _isActive(action),
                  ),
                ),
              ),
        ],
      );
    }

    final longPressComboIds = <String>{
      for (final action in widget.actions)
        if (action['longPressAction'] is String &&
            (action['longPressAction'] as String).isNotEmpty)
          action['longPressAction'] as String,
    };
    final visibleActions = [
      for (final action in widget.actions)
        if (action['hidden'] != true &&
            !longPressComboIds.contains('${action['id']}'))
          action,
    ];
    if (visibleActions.isEmpty) return const SizedBox.shrink();

    final useRow =
        visibleActions.length <= 5 &&
        MediaQuery.textScalerOf(context).scale(14) <= 19;
    final bar = AnimatedBuilder(
      animation: Listenable.merge([
        _chargeController,
        _burstController,
        _tapBounceController,
      ]),
      builder: (context, _) => useRow
          ? Row(
              children: [
                for (final action in visibleActions)
                  Expanded(
                    child: _buildItem(
                      context,
                      action,
                      scheme: scheme,
                      tokens: tokens,
                      disableAnim: disableAnim,
                    ),
                  ),
              ],
            )
          : Wrap(
              alignment: WrapAlignment.spaceEvenly,
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final action in visibleActions)
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 68,
                      maxWidth: 112,
                    ),
                    child: _buildItem(
                      context,
                      action,
                      scheme: scheme,
                      tokens: tokens,
                      disableAnim: disableAnim,
                    ),
                  ),
              ],
            ),
    );
    if (widget.embedded) return bar;
    final isDark = theme.brightness == Brightness.dark;
    final anyActive = visibleActions.any(_isActive);
    final brand = scheme.primary;
    final boxTop = Color.alphaBlend(
      brand.withValues(
        alpha: isDark ? (anyActive ? 0.22 : 0.14) : (anyActive ? 0.12 : 0.08),
      ),
      tokens.surface,
    );
    final boxBottom = Color.alphaBlend(
      brand.withValues(alpha: isDark ? 0.05 : 0.03),
      tokens.surface,
    );
    return AnimatedContainer(
      duration: disableAnim ? Duration.zero : WowDesignTokens.standardMotion,
      curve: WowDesignTokens.outQuintEnter,
      margin: const EdgeInsets.symmetric(vertical: WowDesignTokens.space8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [boxTop, boxBottom],
        ),
        borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
        border: Border.all(
          color: brand.withValues(
            alpha: isDark
                ? (anyActive ? 0.48 : 0.28)
                : (anyActive ? 0.36 : 0.20),
          ),
          width: anyActive ? 1.1 : 0.9,
        ),
        boxShadow: anyActive
            ? [
                BoxShadow(
                  color: brand.withValues(alpha: isDark ? 0.18 : 0.10),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: bar,
    );
  }

  Widget _buildItem(
    BuildContext context,
    Map<String, dynamic> action, {
    required ColorScheme scheme,
    required WowDesignTokens tokens,
    required bool disableAnim,
  }) {
    final id = '${action['id']}';
    final label = '${action['label'] ?? id}';
    final active = _isActive(action);
    final busy = _inFlight.contains(id);
    final count = _statCount(action);
    final hasLongPressCombo = action['longPressAction'] is String;
    final isChargingTarget =
        _chargingTargetIds.contains(id) && _chargeController.value > 0;
    final isBurstTarget =
        _burstTargetIds.contains(id) && _burstController.value > 0;
    final isTapBouncing =
        _bouncingIds.contains(id) && _tapBounceController.value > 0;

    var scale = 1.0;
    if (!disableAnim) {
      if (isBurstTarget) {
        final t = _burstController.value;
        scale = t < 0.4
            ? 1.0 + 0.16 * (t / 0.4)
            : 1.16 - 0.16 * ((t - 0.4) / 0.6);
      } else if (isTapBouncing) {
        final t = _tapBounceController.value;
        scale = t < 0.5
            ? 1.0 + 0.12 * (t / 0.5)
            : 1.12 - 0.12 * ((t - 0.5) / 0.5);
      }
    }

    final shakeX =
        !disableAnim && isChargingTarget && _chargeController.value > 0.35
        ? math.sin(_chargeController.value * 34) * 1.4 * _chargeController.value
        : 0.0;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brand = scheme.primary;
    final idleBg = Color.alphaBlend(
      brand.withValues(alpha: isDark ? 0.15 : 0.09),
      tokens.surface,
    );
    final iconColor = active
        ? sourceContrast(brand)
        : isChargingTarget
        ? brand
        : sourceContrast(idleBg, preferred: brand);
    final labelColor = active || isChargingTarget
        ? brand
        : Color.alphaBlend(
            brand.withValues(alpha: isDark ? 0.34 : 0.28),
            tokens.muted,
          );

    final content = WowPressScale(
      enabled: !busy,
      pressedScale: 0.92,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : () => _onActionTap(action),
        onLongPressStart: hasLongPressCombo && !busy
            ? (_) => _startCharge(action)
            : null,
        onLongPressEnd: hasLongPressCombo ? (_) => _cancelCharge() : null,
        onLongPressCancel: hasLongPressCombo ? _cancelCharge : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
          child: AnimatedOpacity(
            duration: disableAnim ? Duration.zero : WowDesignTokens.fastMotion,
            opacity: busy ? 0.65 : 1.0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 44,
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (isChargingTarget)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: brand.withValues(
                                alpha:
                                    0.12 +
                                    0.14 *
                                        _chargeController.value.clamp(0.0, 1.0),
                              ),
                            ),
                          ),
                        ),
                      if (isChargingTarget)
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _ChargeRingPainter(
                              progress: _chargeController.value,
                              color: brand,
                              trackColor: brand.withValues(alpha: 0.16),
                            ),
                          ),
                        ),
                      if (isBurstTarget && !disableAnim)
                        Positioned.fill(
                          child: CustomPaint(
                            painter: WowParticleBurstPainter(
                              progress: _burstController.value,
                              color: brand,
                              ring: true,
                            ),
                          ),
                        ),
                      Transform.translate(
                        offset: Offset(shakeX, 0),
                        child: Transform.scale(
                          scale: scale,
                          child: AnimatedContainer(
                            duration: disableAnim
                                ? Duration.zero
                                : WowDesignTokens.fastMotion,
                            curve: WowDesignTokens.outQuintEnter,
                            width: 42,
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active ? brand : idleBg,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: active
                                    ? brand
                                    : brand.withValues(
                                        alpha: isDark ? 0.26 : 0.18,
                                      ),
                                width: active ? 1.0 : 0.6,
                              ),
                              boxShadow: active
                                  ? [
                                      BoxShadow(
                                        color: brand.withValues(
                                          alpha: isDark ? 0.40 : 0.28,
                                        ),
                                        blurRadius: 10,
                                        offset: const Offset(0, 3),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Icon(
                              _resolveIcon(
                                action['icon'] as String?,
                                active: active,
                              ),
                              size: 22,
                              color: iconColor,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                if (count != null && count > 0)
                  _buildCountTicker(
                    context,
                    count: count,
                    active: active,
                    brand: brand,
                    scheme: scheme,
                    disableAnim: disableAnim,
                  ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    color: labelColor,
                    fontWeight: active || isChargingTarget
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Tooltip(
      message: hasLongPressCombo ? '$label · ${hostLabel('长按一键三连')}' : label,
      child: Semantics(
        key: ValueKey(('detail-action-bar-item', id)),
        button: true,
        selected: active,
        label: label,
        child: content,
      ),
    );
  }

  Widget _buildCountTicker(
    BuildContext context, {
    required int count,
    required bool active,
    required Color brand,
    required ColorScheme scheme,
    required bool disableAnim,
  }) {
    final text = Text(
      HostStrings.value(count),
      key: ValueKey(count),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: active ? brand : scheme.onSurface,
      ),
    );
    if (disableAnim) return text;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: WowDesignTokens.fastMotion,
        switchInCurve: WowDesignTokens.outQuintEnter,
        switchOutCurve: WowDesignTokens.outQuintEnter,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.25),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: text,
      ),
    );
  }
}

class _ChargeRingPainter extends CustomPainter {
  const _ChargeRingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  final double progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - 4) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawCircle(center, radius, trackPaint);

    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(_ChargeRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
