import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/haptics.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_operation_policy.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';
import 'gallery_action_bar.dart';
import 'gallery_actions.dart';
import 'gallery_interactions.dart';
import 'source_branding.dart';
import 'source_widgets.dart';

/// Unified declarative remote-action container modeled after Bilibili's
/// [GalleryActionBar]. Hosts plugin-declared icon bars, work-scoped
/// interactions, legacy favorite toggles, and secondary form/page actions
/// inside a single source-branded card. Collapses to [SizedBox.shrink] when
/// no remote actions apply (e.g. Read-Only Mode).
class GalleryRemoteActionBox extends StatelessWidget {
  const GalleryRemoteActionBox({
    required this.registry,
    required this.work,
    required this.description,
    this.iconBarActions = const [],
    this.formActions = const [],
    this.extraActions = const [],
    this.busy = false,
    this.onFavoriteTap,
    this.onFavoriteLongPress,
    this.onFormActionTap,
    this.onActionCompleted,
    super.key,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final SourceDescription description;
  final List<Map<String, dynamic>> iconBarActions;
  final List<Map<String, dynamic>> formActions;
  final List<Map<String, dynamic>> extraActions;
  final bool busy;
  final VoidCallback? onFavoriteTap;
  final VoidCallback? onFavoriteLongPress;
  final Future<void> Function(Map<String, dynamic> action)? onFormActionTap;
  final VoidCallback? onActionCompleted;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: registry.gallery,
      builder: (context, _) {
        final currentWork = registry.gallery.present(work);
        final currentData = currentWork.data;
        final validIconBar = [
          for (final action in iconBarActions)
            if (sourceActionAvailable(
              description,
              action,
              scope: '${action['scope'] ?? 'work'}',
              workId: work.id,
              entity: currentData,
            ))
              action,
        ];
        final workInteractions = description.interactions
            .where(
              (v) =>
                  v.scope == 'work' &&
                  (v.placement == 'inline' || v.placement == 'floating') &&
                  v.appliesTo(currentData) &&
                  (v.placement == 'floating'
                      ? (!v.enabled ||
                            description.capabilities.supports(v.operation))
                      : description.capabilities.supports(v.operation)),
            )
            .toList();
        final showLegacyFavorite =
            validIconBar.isEmpty &&
            description.capabilities.supports('favorite') &&
            galleryTargetInteractions(description, 'favorite').isEmpty;
        final secondaryActions = [
          ...formActions,
          for (final action in extraActions)
            if (sourceActionAvailable(
              description,
              action,
              scope: '${action['scope'] ?? 'work'}',
              workId: work.id,
              entity: currentData,
            ))
              action,
        ];
        final noticeRaw = currentData['interactionNotice'];
        final noticeText = noticeRaw == null
            ? ''
            : '${registry.presentUi(work.instanceId, currentData)['interactionNotice'] ?? ''}'
                  .trim();

        final hasPrimaryRow =
            validIconBar.isNotEmpty ||
            workInteractions.isNotEmpty ||
            showLegacyFavorite;
        if (!hasPrimaryRow && secondaryActions.isEmpty && noticeText.isEmpty) {
          return const SizedBox.shrink();
        }

        final primaryTiles = <Widget>[
          for (final action in workInteractions)
            _RemoteInteractionTile(
              key: ValueKey(
                'remote-interaction:${work.instanceId}:${work.id}:${action.id}',
              ),
              registry: registry,
              work: currentWork,
              action: action,
              onCompleted: onActionCompleted,
            ),
          if (showLegacyFavorite)
            _LegacyFavoriteTile(
              work: currentWork,
              busy: busy,
              hasSettings:
                  galleryLongPressAction(description, 'favorite') != null,
              onTap: onFavoriteTap,
              onLongPress: onFavoriteLongPress,
            ),
        ];

        final useRow =
            primaryTiles.length <= 5 &&
            MediaQuery.textScalerOf(context).scale(14) <= 19;
        final anyActive =
            (showLegacyFavorite && currentWork.isFavorite) ||
            workInteractions.any((a) {
              final state = currentData[a.stateKey];
              return state == true ||
                  (a.choices.isNotEmpty && state != 0 && a.accepts(state));
            }) ||
            validIconBar.any((a) {
              final stateKey = a['stateKey'];
              return stateKey is String &&
                  galleryActionValueActive(currentData[stateKey]);
            });

        return SourceActionTheme(
          work.instanceId,
          child: Builder(
            builder: (context) {
              final theme = Theme.of(context);
              final scheme = theme.colorScheme;
              final tokens = WowDesignTokens.of(context);
              final isDark = theme.brightness == Brightness.dark;
              final disableAnim = MediaQuery.disableAnimationsOf(context);
              final brand = scheme.primary;
              final pillBg = Color.alphaBlend(
                brand.withValues(alpha: isDark ? 0.18 : 0.10),
                tokens.surface,
              );
              final pillFg = sourceContrast(pillBg, preferred: brand);
              final pillStyle = TextButton.styleFrom(
                backgroundColor: pillBg,
                foregroundColor: pillFg,
                side: BorderSide(
                  color: brand.withValues(alpha: isDark ? 0.38 : 0.26),
                  width: 0.9,
                ),
                minimumSize: const Size(44, 42),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              );
              final boxTop = Color.alphaBlend(
                brand.withValues(
                  alpha: isDark
                      ? (anyActive ? 0.22 : 0.14)
                      : (anyActive ? 0.12 : 0.08),
                ),
                tokens.surface,
              );
              final boxBottom = Color.alphaBlend(
                brand.withValues(alpha: isDark ? 0.05 : 0.03),
                tokens.surface,
              );

              return AnimatedContainer(
                key: const ValueKey('detail-remote-action-box'),
                duration: disableAnim
                    ? Duration.zero
                    : WowDesignTokens.standardMotion,
                curve: WowDesignTokens.outQuintEnter,
                width: double.infinity,
                margin: const EdgeInsets.symmetric(
                  vertical: WowDesignTokens.space8,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [boxTop, boxBottom],
                  ),
                  borderRadius: BorderRadius.circular(
                    WowDesignTokens.cardRadius,
                  ),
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
                            color: brand.withValues(
                              alpha: isDark ? 0.18 : 0.10,
                            ),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (validIconBar.isNotEmpty)
                      GalleryActionBar(
                        registry: registry,
                        reference: work.ref,
                        actions: validIconBar,
                        entity: currentData,
                        embedded: true,
                        onActionCompleted: onActionCompleted,
                      ),
                    if (validIconBar.isNotEmpty && primaryTiles.isNotEmpty)
                      const SizedBox(height: 6),
                    if (primaryTiles.isNotEmpty)
                      useRow
                          ? Row(
                              children: [
                                for (final tile in primaryTiles)
                                  Expanded(child: tile),
                              ],
                            )
                          : Wrap(
                              alignment: WrapAlignment.spaceEvenly,
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                for (final tile in primaryTiles)
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: 68,
                                      maxWidth: 120,
                                    ),
                                    child: tile,
                                  ),
                              ],
                            ),
                    if (hasPrimaryRow && secondaryActions.isNotEmpty)
                      Divider(
                        height: 14,
                        thickness: 0.6,
                        color: brand.withValues(alpha: isDark ? 0.24 : 0.16),
                      ),
                    if (secondaryActions.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final action in secondaryActions)
                              WowPressScale(
                                enabled: !busy,
                                child: TextButton(
                                  style: pillStyle,
                                  onPressed: busy
                                      ? null
                                      : () => _runSecondary(context, action),
                                  child: Text(
                                    '${registry.presentUi(work.instanceId, action)['label'] ?? action['id']}',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (noticeText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 6, 6, 2),
                        child: Text(
                          noticeText,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _runSecondary(
    BuildContext context,
    Map<String, dynamic> action,
  ) async {
    if (action['page'] == true) {
      context.push(
        browsePath(work.instanceId, SourceActionBinding(action).operation!, {
          ...jsonMap(action['parameters']),
          'id': work.id,
        }),
        extra: '${action['label'] ?? action['id']}',
      );
      return;
    }
    if (onFormActionTap != null) {
      await onFormActionTap!(action);
      return;
    }
    final saved = await showGalleryAction(
      context,
      registry,
      work.ref,
      action,
      entity: work.data,
    );
    if (saved) onActionCompleted?.call();
  }
}

class _RemoteInteractionTile extends StatefulWidget {
  const _RemoteInteractionTile({
    required this.registry,
    required this.work,
    required this.action,
    this.onCompleted,
    super.key,
  });

  final SourceRegistry registry;
  final SourceWork work;
  final SourceInteraction action;
  final VoidCallback? onCompleted;

  @override
  State<_RemoteInteractionTile> createState() => _RemoteInteractionTileState();
}

class _RemoteInteractionTileState extends State<_RemoteInteractionTile> {
  bool _busy = false;

  Future<void> _perform() async {
    if (_busy ||
        !widget.action.enabled ||
        !GalleryInteractionScope.isReady(context)) {
      return;
    }
    final registry = widget.registry;
    final instance = widget.work.instanceId;
    final id = widget.work.id;
    final action = widget.action;
    final session = registry.browseSessionContext(instance);
    unawaited(WowHaptics.lightImpact());
    setState(() => _busy = true);
    try {
      Future<void> run() async {
        if (!mounted ||
            widget.registry != registry ||
            widget.work.instanceId != instance ||
            widget.work.id != id ||
            session != registry.browseSessionContext(instance)) {
          return;
        }
        await performGalleryInteraction(
          context,
          registry,
          instance,
          id,
          action,
          entity: widget.work.data,
        );
      }

      if (action.placement == 'floating') {
        await registry.queueInteraction(instance, action.scope, id, run);
      } else {
        await run();
      }
      widget.onCompleted?.call();
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final current = widget.work.data;
    final state = current[action.stateKey];
    final known = action.accepts(state);
    final active =
        state == true || (action.choices.isNotEmpty && state != 0 && known);
    final isDownvote = action.choices.isNotEmpty && state == -1;
    final countRaw = action.countKey == null
        ? null
        : jsonMap(current['stats'])[action.countKey];
    final count = countRaw is num ? countRaw.toInt() : null;
    final disabled =
        !action.enabled ||
        !GalleryInteractionScope.isReady(context) ||
        _busy ||
        (action.placement != 'floating' &&
            widget.registry.interactionBusy(
              widget.work.instanceId,
              action.scope,
              widget.work.id,
            ));
    final displayedAction = SourceInteraction.fromJson(
      widget.registry.presentUi(widget.work.instanceId, action.data),
    );
    final label = action.choices.isEmpty
        ? displayedAction.label
        : '${displayedAction.label}${known ? ' · ${displayedAction.choices.where((c) => c['value'] == state).firstOrNull?['label'] ?? ''}' : ''}'
              .replaceAll(RegExp(r'\s*·\s*$'), '');
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final accent = isDownvote ? scheme.error : scheme.primary;
    final idleBg = !action.enabled
        ? tokens.subtle
        : Color.alphaBlend(
            scheme.primary.withValues(alpha: isDark ? 0.15 : 0.09),
            tokens.surface,
          );
    final iconColor = !action.enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : active
        ? sourceContrast(accent)
        : sourceContrast(idleBg, preferred: scheme.primary);
    final labelColor = !action.enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : active
        ? accent
        : Color.alphaBlend(
            scheme.primary.withValues(alpha: isDark ? 0.34 : 0.28),
            tokens.muted,
          );
    final iconData = isDownvote
        ? Icons.thumb_down_rounded
        : action.choices.isNotEmpty && state == 1
        ? Icons.thumb_up_rounded
        : !known && action.enabled
        ? Icons.help_outline
        : interactionIcon(action, active);
    final longAction = galleryLongPressAction(
      widget.registry.cachedDescription(widget.work.instanceId),
      action.id,
    );
    final hint = !action.enabled
        ? action.disabledReason ?? displayedAction.label
        : !known
        ? '${displayedAction.label} · ${ht('rExtraVerificationPending12')}'
        : active
        ? ht('hCancel394', [displayedAction.label])
        : longAction != null
        ? '$label${ht('rExtraHoldForSettings2')}'
        : label;

    return Tooltip(
      message: hint,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: active,
        enabled: !disabled,
        label: hint,
        onTap: disabled ? null : _perform,
        child: ExcludeSemantics(
          child: WowPressScale(
            enabled: !disabled,
            pressedScale: 0.92,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: disabled ? null : _perform,
              onLongPress: _busy || longAction == null
                  ? null
                  : () async {
                      final saved = await showGalleryAction(
                        context,
                        widget.registry,
                        widget.work.ref,
                        longAction,
                        entity: current,
                      );
                      if (saved) widget.onCompleted?.call();
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                child: AnimatedOpacity(
                  duration: disableAnim
                      ? Duration.zero
                      : WowDesignTokens.fastMotion,
                  opacity: _busy ? 0.65 : 1.0,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedContainer(
                        duration: disableAnim
                            ? Duration.zero
                            : WowDesignTokens.fastMotion,
                        curve: WowDesignTokens.outQuintEnter,
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: !action.enabled
                              ? scheme.onSurface.withValues(alpha: 0.08)
                              : active
                              ? accent
                              : idleBg,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: !action.enabled
                                ? scheme.onSurface.withValues(alpha: 0.14)
                                : active
                                ? accent
                                : scheme.primary.withValues(
                                    alpha: isDark ? 0.26 : 0.18,
                                  ),
                            width: active && action.enabled ? 1.0 : 0.6,
                          ),
                          boxShadow: active && action.enabled
                              ? [
                                  BoxShadow(
                                    color: accent.withValues(
                                      alpha: isDark ? 0.40 : 0.28,
                                    ),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ]
                              : null,
                        ),
                        child: _busy
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: iconColor,
                                ),
                              )
                            : WowActivationBurst(
                                active: active && action.enabled,
                                color: accent,
                                particles: !isDownvote,
                                child: Icon(
                                  iconData,
                                  size: 22,
                                  color: iconColor,
                                ),
                              ),
                      ),
                      const SizedBox(height: 3),
                      if (count != null && count > 0)
                        _AnimatedCountTicker(
                          count: count,
                          disableAnim: disableAnim,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: active && action.enabled
                                ? accent
                                : scheme.onSurface,
                          ),
                        ),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: labelColor,
                          fontWeight: active && action.enabled
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LegacyFavoriteTile extends StatelessWidget {
  const _LegacyFavoriteTile({
    required this.work,
    required this.busy,
    required this.hasSettings,
    this.onTap,
    this.onLongPress,
  });

  final SourceWork work;
  final bool busy;
  final bool hasSettings;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = WowDesignTokens.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final active = work.isFavorite;
    final label = ht(active ? 'rExtraFavorited27' : 'hFavorite449');
    final tooltip = hasSettings
        ? '$label${ht('rExtraHoldForSettings2')}'
        : label;
    final rawCount = jsonMap(work.data['stats'])['bookmarks'];
    final count = rawCount is num ? rawCount.toInt() : null;
    final accent = scheme.primary;
    final idleBg = Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.15 : 0.09),
      tokens.surface,
    );
    final iconColor = active
        ? sourceContrast(accent)
        : sourceContrast(idleBg, preferred: accent);
    final labelColor = active
        ? accent
        : Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.34 : 0.28),
            tokens.muted,
          );

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: active,
        enabled: onTap != null && !busy,
        label: tooltip,
        child: WowPressScale(
          enabled: onTap != null && !busy,
          pressedScale: 0.92,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: busy ? null : onTap,
            onLongPress: busy || !hasSettings ? null : onLongPress,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: AnimatedOpacity(
                duration: disableAnim
                    ? Duration.zero
                    : WowDesignTokens.fastMotion,
                opacity: busy ? 0.65 : 1.0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: disableAnim
                          ? Duration.zero
                          : WowDesignTokens.fastMotion,
                      curve: WowDesignTokens.outQuintEnter,
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active ? accent : idleBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: active
                              ? accent
                              : accent.withValues(alpha: isDark ? 0.26 : 0.18),
                          width: active ? 1.0 : 0.6,
                        ),
                        boxShadow: active
                            ? [
                                BoxShadow(
                                  color: accent.withValues(
                                    alpha: isDark ? 0.40 : 0.28,
                                  ),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ]
                            : null,
                      ),
                      child: WowActivationBurst(
                        active: active,
                        color: accent,
                        particles: true,
                        child: Icon(
                          active ? Icons.favorite : Icons.favorite_border,
                          size: 22,
                          color: iconColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    if (count != null && count > 0)
                      _AnimatedCountTicker(
                        count: count,
                        disableAnim: disableAnim,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: active ? accent : scheme.onSurface,
                        ),
                      ),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: labelColor,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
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
  }
}

class _AnimatedCountTicker extends StatelessWidget {
  const _AnimatedCountTicker({
    required this.count,
    required this.disableAnim,
    required this.style,
  });

  final int count;
  final bool disableAnim;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      HostStrings.value(count),
      key: ValueKey(count),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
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
