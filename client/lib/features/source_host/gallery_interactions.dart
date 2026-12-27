import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../plugins/bookmark_linkage.dart';
import '../../plugins/source_downloads.dart';
import '../../core/design_tokens.dart';
import 'package:wowgallery/plugins/source_operation_policy.dart';
import '../../core/host_strings.dart';
import 'package:flutter/foundation.dart' show listEquals;
import '../../shared/widgets/wow_containers.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import 'gallery_comments.dart';
import 'source_widgets.dart';
import 'source_branding.dart';
import 'gallery_actions.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';

/// Remote interactions wait for the entry's current account declaration.
class GalleryInteractionScope extends InheritedWidget {
  const GalleryInteractionScope({
    required this.ready,
    required super.child,
    super.key,
  });
  final bool ready;
  static bool isReady(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GalleryInteractionScope>()
          ?.ready ??
      true;
  @override
  bool updateShouldNotify(GalleryInteractionScope oldWidget) =>
      ready != oldWidget.ready;
}

IconData interactionIcon(SourceInteraction action, bool active) =>
    switch (action.icon) {
      'heart' => active ? Icons.favorite : Icons.favorite_border,
      'like' => active ? Icons.favorite : Icons.favorite_border,
      'bookmark' => active ? Icons.bookmark : Icons.bookmark_border,
      'repost' => Icons.repeat,
      'follow' =>
        active ? Icons.person_remove_outlined : Icons.person_add_outlined,
      'favorite' => active ? Icons.favorite : Icons.favorite_border,
      'vote' => Icons.how_to_vote_outlined,
      _ => Icons.touch_app_outlined,
    };

Future<void> finishGalleryBookmark(
  BuildContext context,
  SourceRegistry registry,
  SourceWork work,
  Map<String, dynamic> receipt,
  bool Function() current, {
  required bool wasFavorite,
  bool journaled = false,
}) => afterBookmark(
  registry,
  work,
  receipt: receipt,
  wasFavorite: wasFavorite,
  journaled: journaled,
  current: current,
  download: (complete) async {
    if (!context.mounted || !current()) return;
    final queue = await ProviderScope.containerOf(
      context,
      listen: false,
    ).read(sourceDownloadsProvider.future);
    if (current()) await queue.enqueue(complete, applyBookmark: false);
  },
  onFailure: (error) {
    if (context.mounted && current()) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  },
);

Future<void> toggleGalleryBookmark(
  BuildContext context,
  SourceRegistry registry,
  SourceWork work,
  SourceDescription? description, {
  ValueChanged<SourceWork>? onChanged,
}) async {
  final instance = work.instanceId;
  final session = registry.browseSessionContext(instance);
  bool current() =>
      context.mounted &&
      GalleryInteractionScope.isReady(context) &&
      session == registry.browseSessionContext(instance);
  if (!current()) return;
  final interaction = galleryTargetInteractions(
    registry.cachedDescription(instance) ?? description,
    'favorite',
  ).firstOrNull;
  if (interaction != null) {
    await performGalleryInteraction(
      context,
      registry,
      instance,
      work.id,
      interaction,
      entity: work.data,
    );
    return;
  }
  await withBookmarkIntent(registry, work.ref, () async {
    final desired = !work.isFavorite;
    final receipt = await registry.call(instance, 'favorite', {
      'id': work.id,
      'value': desired,
    });
    if (!context.mounted || !current()) return;
    if (!bookmarkConfirmed(receipt, desired)) {
      throw registry.responseError(
        instance,
        receipt,
        ht('rExtraResultNeedsVerificationReloadOrCheckThe10'),
        code: 'pending_write',
      );
    }
    onChanged?.call(
      SourceWork.fromJson(instance, {...work.data, 'isFavorite': desired}),
    );
    if (desired && context.mounted && current()) {
      await finishGalleryBookmark(
        context,
        registry,
        work,
        receipt,
        current,
        wasFavorite: false,
      );
    }
  });
}

bool _isBookmark(SourceInteraction action) =>
    action.scope == 'work' &&
    action.stateKey == 'isFavorite' &&
    (action.operation == 'favorite' || action.id == 'favorite');

Future<void> performGalleryInteraction(
  BuildContext context,
  SourceRegistry registry,
  String instance,
  String id,
  SourceInteraction action, {
  Map<String, dynamic>? entity,
}) async {
  Future<void> run() => _performInteraction(
    context,
    registry,
    instance,
    id,
    action,
    entity: entity,
  );
  if (_isBookmark(action)) {
    await withBookmarkIntent(registry, WorkRef(instance, id), run);
  } else {
    await run();
  }
}

Future<void> _performInteraction(
  BuildContext context,
  SourceRegistry registry,
  String instance,
  String id,
  SourceInteraction action, {
  Map<String, dynamic>? entity,
}) async {
  final session = registry.browseSessionContext(instance);
  Map<String, dynamic>? currentEntity() {
    if (entity == null || '${entity['id']}' != id) return null;
    return action.scope == 'creator'
        ? registry.gallery.entity(instance, 'creator', entity)
        : registry.gallery.present(SourceWork.fromJson(instance, entity)).data;
  }

  bool ready() {
    if (!context.mounted ||
        !GalleryInteractionScope.isReady(context) ||
        session != registry.browseSessionContext(instance) ||
        entity != null && '${entity['id']}' != id ||
        !action.enabled ||
        !action.appliesTo(currentEntity())) {
      return false;
    }
    final description = registry.cachedDescription(instance);
    if (description == null) return !action.requiresEntity;
    final current = description.interactions
        .where((v) => v.id == action.id && v.scope == action.scope)
        .firstOrNull;
    return current != null &&
        current.enabled &&
        description.capabilities.supports(current.operation) &&
        current.operation == action.operation &&
        current.read == action.read &&
        current.stateKey == action.stateKey &&
        current.accountCredential == action.accountCredential &&
        current.confirmationRequired == action.confirmationRequired &&
        listEquals(
          current.choices.map((v) => v['value']).toList(),
          action.choices.map((v) => v['value']).toList(),
        ) &&
        current.appliesTo(currentEntity());
  }

  if (!context.mounted || !ready()) return;
  if (registry.interactionBusy(instance, action.scope, id)) return;
  final identity = registry
      .cachedDescription(instance)
      ?.auth
      .data['identityOperation'];
  if (identity is String) await registry.call(instance, identity, {});
  if (!context.mounted || !ready()) return;
  final pending = await registry.pendingInteraction(
    instance,
    action.accountCredential,
    action.operation,
    id,
  );
  if (!context.mounted || !ready()) return;
  final read = await registry.call(instance, action.read, {'id': id});
  if (!context.mounted || !ready()) return;
  if (pending != null) {
    final stillPending = await registry.pendingInteraction(
      instance,
      action.accountCredential,
      action.operation,
      id,
    );
    if (!context.mounted || !ready()) return;
    showWowToast(
      context,
      stillPending == null
          ? ht('hStateVerifiedTapAgainToChooseAn672')
          : ht('hResultStillNeedsVerificationPleaseCheckThe95'),
      tone: WowToastTone.error,
    );
    return;
  }
  if (!action.accepts(read[action.stateKey])) {
    throw PluginExecutionException(
      ht('hCouldNotReadTheInteractionStateCheck516'),
      code: 'pending_write',
    );
  }
  final active =
      read[action.stateKey] == true || read['followState'] == 'pending';
  Object desired = !active;
  if (action.choices.isNotEmpty) {
    final selected = await showWowActionSheet<Object>(
      context: context,
      builder: (context) {
        HostStrings.bind(context);
        final displayed = SourceInteraction.fromJson(
          registry.presentUi(instance, action.data),
        );
        return WowActionSheet(
          sections: [
            WowActionSection(
              children: [
                for (final choice in displayed.choices)
                  ListTile(
                    leading: SourceBrandMark(
                      instance,
                      bare: true,
                      icon: choice['value'] == 1
                          ? Icons.thumb_up_outlined
                          : choice['value'] == -1
                          ? Icons.thumb_down_outlined
                          : Icons.remove_circle_outline,
                    ),
                    title: Text('${choice['label']}'),
                    selected: choice['value'] == read[action.stateKey],
                    onTap: () => Navigator.pop(context, choice['value']),
                  ),
              ],
            ),
          ],
        );
      },
    );
    if (selected == null || !context.mounted || !ready()) {
      return;
    }
    desired = selected;
  }
  if (action.confirmationRequired) {
    final confirmed = await showWowActionSheet<bool>(
      context: context,
      builder: (context) {
        HostStrings.bind(context);
        final displayed = SourceInteraction.fromJson(
          registry.presentUi(instance, action.data),
        );
        return WowActionSheet(
          sections: [
            WowActionSection(
              children: [
                ListTile(
                  leading: SourceBrandMark(
                    instance,
                    icon: interactionIcon(action, active),
                    bare: true,
                    selected: active,
                  ),
                  title: Text(
                    desired == true
                        ? displayed.label
                        : ht('hCancel394', [displayed.label]),
                  ),
                  onTap: () => Navigator.pop(context, true),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (confirmed != true || !context.mounted || !ready()) {
      return;
    }
  }
  if (!context.mounted || !ready()) return;
  final result = await registry.call(instance, action.operation, {
    'id': id,
    'value': desired,
  });
  if (_isBookmark(action) &&
      entity != null &&
      desired == true &&
      !active &&
      context.mounted &&
      ready()) {
    await finishGalleryBookmark(
      context,
      registry,
      SourceWork.fromJson(instance, entity),
      result,
      ready,
      wasFavorite: active,
      journaled: true,
    );
  }
  if (context.mounted && ready() && result['confirmed'] != true) {
    showWowToast(
      context,
      sourceError(
        registry.responseError(
          instance,
          result,
          ht('rExtraResultNeedsVerificationReloadOrCheckThe10'),
          code: 'pending_write',
        ),
      ),
      tone: WowToastTone.error,
    );
  }
}

class GalleryInteractionButton extends StatefulWidget {
  const GalleryInteractionButton(
    this.registry,
    this.instance,
    this.id,
    this.action, {
    required this.entity,
    this.compact = false,
    super.key,
  });
  final SourceRegistry registry;
  final String instance, id;
  final SourceInteraction action;
  final Map<String, dynamic> entity;
  final bool compact;
  @override
  State<GalleryInteractionButton> createState() =>
      _GalleryInteractionButtonState();
}

class _GalleryInteractionButtonState extends State<GalleryInteractionButton> {
  bool _busy = false;
  Future<void> _perform() async {
    if (_busy ||
        !widget.action.enabled ||
        !GalleryInteractionScope.isReady(context)) {
      return;
    }
    final registry = widget.registry;
    final instance = widget.instance, id = widget.id;
    final action = widget.action;
    final session = registry.browseSessionContext(instance);
    setState(() => _busy = true);
    try {
      Future<void> perform() async {
        if (!mounted ||
            widget.registry != registry ||
            widget.instance != instance ||
            widget.id != id ||
            widget.action.id != action.id ||
            widget.action.scope != action.scope ||
            session != registry.browseSessionContext(instance)) {
          return;
        }
        await performGalleryInteraction(
          context,
          registry,
          instance,
          id,
          action,
          entity: widget.entity,
        );
      }

      if (action.placement == 'floating') {
        await registry.queueInteraction(instance, action.scope, id, perform);
      } else {
        await perform();
      }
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
    HostStrings.bind(context);
    return ListenableBuilder(
      listenable: widget.registry.gallery,
      builder: (context, _) {
        final action = widget.action;
        final current = action.scope == 'creator'
            ? widget.registry.gallery.entity(
                widget.instance,
                'creator',
                widget.entity,
              )
            : widget.registry.gallery
                  .present(SourceWork.fromJson(widget.instance, widget.entity))
                  .data;
        if (!action.appliesTo(current)) return const SizedBox.shrink();
        final state = current[action.stateKey];
        final active =
            state == true ||
            action.choices.isNotEmpty && state != 0 && action.accepts(state);
        final pending = current['followState'] == 'pending';
        final label = pending
            ? ht('hAwaitingApprovalTapToCancel173')
            : action.isFollow
            ? (active ? ht('hFollowing577') : ht('hFollow229'))
            : action.choices.isEmpty
            ? action.label
            : '${action.label} · ${action.choices.where((c) => c['value'] == state).firstOrNull?['label'] ?? ht('rExtraVerificationPending12')}';
        final count = action.countKey == null
            ? null
            : jsonMap(current['stats'])[action.countKey];
        final disabled =
            !action.enabled ||
            !GalleryInteractionScope.isReady(context) ||
            _busy ||
            action.placement != 'floating' &&
                widget.registry.interactionBusy(
                  widget.instance,
                  action.scope,
                  widget.id,
                );
        if (action.placement == 'floating') {
          final known = action.accepts(state);
          final hint = !action.enabled
              ? action.disabledReason ?? action.label
              : !known
              ? '${action.label} · ${ht('rExtraVerificationPending12')}'
              : active
              ? ht('hCancel394', [action.label])
              : action.label;
          final colors = Theme.of(context).colorScheme;
          return SizedBox(
            width: 56,
            height: 56,
            child: Tooltip(
              message: hint,
              excludeFromSemantics: true,
              child: Semantics(
                label: hint,
                enabled: !disabled,
                button: true,
                onTap: disabled ? null : _perform,
                child: ExcludeSemantics(
                  child: WowPressScale(
                    enabled: !disabled,
                    child: IconButton.filledTonal(
                      onPressed: disabled ? null : _perform,
                      style: IconButton.styleFrom(
                        backgroundColor: colors.primaryContainer,
                        disabledBackgroundColor: _busy
                            ? colors.primaryContainer
                            : null,
                        foregroundColor: colors.onPrimaryContainer,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: _busy
                          ? SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.onPrimaryContainer,
                              ),
                            )
                          : WowActivationBurst(
                              active: active,
                              color: colors.primary,
                              particles: true,
                              child: Icon(
                                !known && action.enabled
                                    ? Icons.help_outline
                                    : interactionIcon(action, active),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return SourceActionTheme(
          widget.instance,
          child: Builder(
            builder: (context) {
              final theme = Theme.of(context);
              final scheme = theme.colorScheme;
              final isDark = theme.brightness == Brightness.dark;
              final isFollow = action.isFollow;
              final isDownvote = action.choices.isNotEmpty && state == -1;
              final ctaBg =
                  theme.filledButtonTheme.style?.backgroundColor?.resolve({}) ??
                  scheme.primary;
              final ctaFg = sourceContrast(ctaBg);
              final needsDarkEdge = ctaBg.computeLuminance() < 0.04 && isDark;

              final Color bg;
              final Color fg;
              final BorderSide border;
              if (isFollow) {
                if (pending) {
                  bg = scheme.surfaceContainerHighest;
                  fg = scheme.primary;
                  border = BorderSide(
                    color: scheme.primary.withValues(alpha: 0.45),
                    width: 1,
                  );
                } else if (active) {
                  bg = scheme.surfaceContainerHighest;
                  fg = scheme.onSurfaceVariant;
                  border = BorderSide(color: scheme.outlineVariant, width: 1);
                } else {
                  bg = ctaBg;
                  fg = ctaFg;
                  border = needsDarkEdge
                      ? BorderSide(color: scheme.outlineVariant, width: 1)
                      : BorderSide.none;
                }
              } else if (active) {
                bg = isDownvote ? scheme.errorContainer : ctaBg;
                fg = isDownvote ? scheme.onErrorContainer : ctaFg;
                border = !isDownvote && needsDarkEdge
                    ? BorderSide(color: scheme.outlineVariant, width: 1)
                    : BorderSide.none;
              } else {
                bg = Color.alphaBlend(
                  scheme.primary.withValues(alpha: isDark ? 0.14 : 0.08),
                  scheme.surfaceContainerHighest,
                );
                fg = sourceContrast(bg, preferred: scheme.primary);
                border = BorderSide(
                  color: scheme.primary.withValues(alpha: isDark ? 0.30 : 0.22),
                  width: 1,
                );
              }

              final iconData = pending
                  ? Icons.schedule_rounded
                  : isFollow
                  ? (active
                        ? Icons.how_to_reg_rounded
                        : Icons.person_add_alt_1_rounded)
                  : action.choices.isNotEmpty && state == -1
                  ? Icons.thumb_down_rounded
                  : action.choices.isNotEmpty && state == 1
                  ? Icons.thumb_up_rounded
                  : interactionIcon(action, active);
              final disableAnim = MediaQuery.disableAnimationsOf(context);
              final displayLabel =
                  '$label${count == null ? '' : ' ${HostStrings.value(count)}'}';

              return WowPressScale(
                enabled: !disabled,
                child: Tooltip(
                  message: label,
                  child: GestureDetector(
                    onLongPress: _busy
                        ? null
                        : () async {
                            final longAction = galleryLongPressAction(
                              widget.registry.cachedDescription(
                                widget.instance,
                              ),
                              widget.action.id,
                            );
                            if (longAction != null) {
                              await showGalleryAction(
                                context,
                                widget.registry,
                                widget.action.scope == 'creator'
                                    ? CreatorRef(widget.instance, widget.id)
                                    : WorkRef(widget.instance, widget.id),
                                longAction,
                                entity: current,
                              );
                            }
                          },
                    child: TextButton(
                      onPressed: disabled ? null : _perform,
                      style: TextButton.styleFrom(
                        backgroundColor: bg,
                        foregroundColor: fg,
                        side: border,
                        minimumSize: const Size(48, 48),
                        padding: widget.compact
                            ? EdgeInsets.zero
                            : const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: WowActivationBurst(
                        active: active && !pending,
                        color: isDownvote ? scheme.error : scheme.primary,
                        particles: !isDownvote,
                        child: AnimatedSwitcher(
                          duration: disableAnim
                              ? Duration.zero
                              : WowDesignTokens.standardMotion,
                          child: widget.compact
                              ? Semantics(
                                  key: ValueKey((active, pending, state)),
                                  label: label,
                                  child: Icon(iconData, size: 21),
                                )
                              : Row(
                                  key: ValueKey((active, pending, state)),
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(iconData, size: 18),
                                    const SizedBox(width: 6),
                                    Text(
                                      displayLabel,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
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
            },
          ),
        );
      },
    );
  }
}

class GalleryInteractionRow extends StatelessWidget {
  const GalleryInteractionRow(
    this.registry,
    this.work,
    this.description, {
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final SourceDescription description;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return SourceActionTheme(
      work.instanceId,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (work.data['interactionNotice'] != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '${registry.presentUi(work.instanceId, work.data)['interactionNotice']}',
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (bodyCommentsAction(description) == null &&
                    description.commentEditor.isNotEmpty &&
                    SourceComments(description, work.id).read != null)
                  Builder(
                    builder: (context) {
                      final scheme = Theme.of(context).colorScheme;
                      return WowPressScale(
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            backgroundColor: scheme.surfaceContainerHighest,
                            foregroundColor: scheme.onSurface,
                            side: BorderSide(
                              color: scheme.outlineVariant,
                              width: 1,
                            ),
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () =>
                              openGalleryComments(context, registry, work.ref),
                          icon: const Icon(Icons.chat_bubble_outline, size: 18),
                          label: Text(
                            '${description.commentEditor['title'] ?? hostLabel('评论')} ${jsonMap(work.data['stats'])['replies'] ?? ''}'
                                .trim(),
                          ),
                        ),
                      );
                    },
                  ),
                for (final action in description.interactions.where(
                  (v) =>
                      v.scope == 'work' &&
                      v.placement == 'inline' &&
                      v.appliesTo(registry.gallery.present(work).data) &&
                      description.capabilities.supports(v.operation),
                ))
                  GalleryInteractionButton(
                    registry,
                    work.instanceId,
                    work.id,
                    action,
                    entity: work.data,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Map<String, dynamic>? bodyCommentsAction(SourceDescription description) {
  final action = SourceComments(description).page?.data;
  return action?['placement'] == 'body' ? action : null;
}

bool workMatchesCommentsAction(SourceDescription description, WorkRef work) =>
    SourceComments(description, work.id).applicable;

class GalleryFloatingInteractions extends StatelessWidget {
  const GalleryFloatingInteractions(
    this.registry,
    this.work,
    this.description, {
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final SourceDescription description;
  @override
  Widget build(BuildContext context) => SourceActionTheme(
    work.instanceId,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        for (final action in description.interactions.where(
          (a) =>
              a.scope == 'work' &&
              a.placement == 'floating' &&
              a.appliesTo(registry.gallery.present(work).data),
        ))
          GalleryInteractionButton(
            registry,
            work.instanceId,
            work.id,
            action,
            key: ValueKey('${work.instanceId}:${work.id}:${action.id}'),
            entity: work.data,
          ),
      ],
    ),
  );
}
