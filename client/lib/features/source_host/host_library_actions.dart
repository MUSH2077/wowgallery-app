import 'dart:math' as math;

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/ingestion_preferences.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/local_favorites.dart';
import '../../library/library_activity.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'local_favorites_screen.dart';
import 'offline_ingest_sheet.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

Future<void> importLibraryWork(
  SourceRegistry registry,
  SourceWork work, {
  bool toggleStar = false,
  LocalFavoriteStore? library,
}) async {
  final store = library ?? await registry.localFavorites;
  if (toggleStar && store.find(work.ref) != null) {
    await store.toggleStar(work.ref);
    return;
  }
  final cover = registry.cachedCover(work);
  final lease = cover == null ? null : registry.retainMedia(cover);
  try {
    await store.add(
      work,
      registry.store.find(work.instanceId),
      starred: false,
      toggleStar: toggleStar,
      cachedCover: cover,
      coverKind: registry.cachedCoverKind(work),
      coverEpoch: registry.favoriteCoverEpoch(work.instanceId),
    );
  } finally {
    lease?.release();
  }
}

/// Runs library import or star while honoring per-source automatic offline
/// ingestion preferences. When auto-offline is enabled for this source/media
/// type and the work is being imported for the first time, opens the unified
/// instant configuration sheet (Approach 2).
Future<void> importLibraryWorkInteractive(
  BuildContext context,
  WidgetRef ref,
  SourceRegistry registry,
  SourceWork work, {
  bool toggleStar = false,
  LocalFavoriteStore? library,
  String? currentAssetId,
}) async {
  final store = library ?? await registry.localFavorites;
  final alreadyInLibrary = store.find(work.ref) != null;
  if (!alreadyInLibrary && context.mounted) {
    final prefs = IngestionPreferencesStore(registry.store.preferences);
    final desc = registry.cachedDescription(work.instanceId);
    final autoOffline = prefs.shouldAutoOfflineWork(work, description: desc);
    prefs.dispose();
    if (autoOffline) {
      await runOfflineIngestFlow(
        context,
        ref,
        registry,
        work,
        trigger: toggleStar
            ? OfflineIngestTrigger.autoOnStar
            : OfflineIngestTrigger.autoOnImport,
        currentAssetId: currentAssetId,
      );
      return;
    }
  }
  await importLibraryWork(
    registry,
    work,
    toggleStar: toggleStar,
    library: store,
  );
}

enum WorkLibraryActionsVariant { inline, floatingDock }

class WorkLibraryActions extends ConsumerWidget {
  const WorkLibraryActions(
    this.registry,
    this.work, {
    this.trailing = const [],
    this.showTray = false,
    this.showStar = true,
    this.variant = WorkLibraryActionsVariant.inline,
    super.key,
  });
  final SourceRegistry registry;
  final SourceWork work;
  final List<Widget> trailing;
  final bool showTray;
  final bool showStar;
  final WorkLibraryActionsVariant variant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final store = ref.watch(localFavoritesProvider).asData?.value;
    final activity = ref.watch(libraryActivityProvider(registry));
    final key = libraryWorkKey(work.ref);
    final busy = activity.busy(key);
    final hostTheme = HostTheme.of(context);
    final hostAccent = hostActionAccentColor(hostTheme);
    final starAccent = hostActionAccentColor(
      hostTheme,
      tone: HostActionTone.star,
    );

    Future<void> perform(
      String operation,
      Future<void> Function() action,
    ) async {
      try {
        await activity.run(key, operation, action);
      } catch (error) {
        if (context.mounted) {
          showWowToast(context, sourceError(error), tone: WowToastTone.error);
        }
      }
    }

    Widget buildActions() {
      final item = store?.find(work.ref);
      final imported = item != null;
      final starred = item?.starred == true;
      final disableAnim = MediaQuery.disableAnimationsOf(context);
      final isDark = Theme.of(context).brightness == Brightness.dark;
      if (variant == WorkLibraryActionsVariant.floatingDock) {
        final onSurface = Theme.of(context).colorScheme.onSurface;
        final importLabel = imported
            ? ht('hInLibrary584')
            : ht('hAddWorkToLibrary691');
        final starLabel = starred ? ht('hUnstar398') : ht('hStar68');
        final dockStyle = IconButton.styleFrom(
          minimumSize: const Size.square(48),
          iconSize: 22,
          foregroundColor: onSurface,
        );
        final importedFg = Theme.of(context).colorScheme.onPrimary;
        final idleFg = onSurface.withValues(alpha: 0.85);
        return RepaintBoundary(
          key: const ValueKey('detail-library-dock'),
          child: WowGlassSurface(
            borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Material(
              type: MaterialType.transparency,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WowPressScale(
                    enabled: !busy && store != null,
                    child: Tooltip(
                      message: importLabel,
                      child: GestureDetector(
                        onLongPress: busy || store == null
                            ? null
                            : () => editLocalFavorite(
                                context,
                                ref,
                                registry,
                                work,
                              ),
                        child: IconButton(
                          style: dockStyle.copyWith(
                            padding: const WidgetStatePropertyAll(
                              EdgeInsets.zero,
                            ),
                          ),
                          icon: activity.action(key) == 'import'
                              ? HostActionProgress(color: hostAccent)
                              : AnimatedContainer(
                                  duration: disableAnim
                                      ? Duration.zero
                                      : WowDesignTokens.fastMotion,
                                  curve: WowDesignTokens.outQuintEnter,
                                  width: 36,
                                  height: 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: imported
                                        ? hostAccent
                                        : Colors.transparent,
                                    border: Border.all(
                                      color: imported
                                          ? hostAccent
                                          : onSurface.withValues(alpha: 0.22),
                                      width: imported ? 1.0 : 1.1,
                                    ),
                                    boxShadow: imported
                                        ? [
                                            BoxShadow(
                                              color: hostAccent.withValues(
                                                alpha: isDark ? 0.42 : 0.26,
                                              ),
                                              blurRadius: 10,
                                              offset: const Offset(0, 2),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: WowActivationBurst(
                                    active: imported,
                                    color: hostAccent,
                                    particles: true,
                                    liftDy: -2.5,
                                    child: Icon(
                                      imported
                                          ? Icons.library_add_check_rounded
                                          : Icons.library_add_outlined,
                                      size: 20,
                                      color: imported ? importedFg : idleFg,
                                    ),
                                  ),
                                ),
                          onPressed: busy || store == null
                              ? null
                              : () => imported
                                    ? editLocalFavorite(
                                        context,
                                        ref,
                                        registry,
                                        work,
                                      )
                                    : perform(
                                        'import',
                                        () => importLibraryWorkInteractive(
                                          context,
                                          ref,
                                          registry,
                                          work,
                                          library: store,
                                        ),
                                      ),
                        ),
                      ),
                    ),
                  ),
                  if (showStar)
                    WowPressScale(
                      enabled: !busy && store != null,
                      child: Tooltip(
                        message: starLabel,
                        child: IconButton(
                          style: dockStyle.copyWith(
                            foregroundColor: WidgetStatePropertyAll(
                              starred ? starAccent : onSurface,
                            ),
                          ),
                          icon: activity.action(key) == 'star'
                              ? HostActionProgress(color: starAccent)
                              : WowActivationBurst(
                                  active: starred,
                                  color: starAccent,
                                  rotateRadians: 72 * math.pi / 180,
                                  particles: true,
                                  child: Icon(
                                    starred
                                        ? Icons.star_rounded
                                        : Icons.star_outline,
                                    size: 22,
                                  ),
                                ),
                          onPressed: busy || store == null
                              ? null
                              : () => perform(
                                  'star',
                                  () => importLibraryWorkInteractive(
                                    context,
                                    ref,
                                    registry,
                                    work,
                                    toggleStar: true,
                                    library: store,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ...trailing,
                ],
              ),
            ),
          ),
        );
      }
      final actionsWrap = Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          WowPressScale(
            enabled: !busy && store != null,
            child: HostActionTheme(
              instanceId: work.instanceId,
              mark: true,
              selected: imported,
              child: Tooltip(
                message: ht('hWorkMetadataStaysOnThisDeviceOriginals693'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  enableFeedback: false,
                  onLongPress: busy || store == null
                      ? null
                      : () => editLocalFavorite(context, ref, registry, work),
                  child: FilledButton.tonalIcon(
                    icon: activity.action(key) == 'import'
                        ? const HostActionProgress()
                        : WowActivationBurst(
                            active: imported,
                            color: hostAccent,
                            particles: false,
                            liftDy: -3.0,
                            child: Icon(
                              imported
                                  ? Icons.library_add_check_rounded
                                  : Icons.library_add_outlined,
                              size: 20,
                            ),
                          ),
                    label: Text(
                      imported
                          ? ht('hInLibrary584')
                          : ht('hAddWorkToLibrary691'),
                    ),
                    onPressed: busy || store == null
                        ? null
                        : () => imported
                              ? editLocalFavorite(context, ref, registry, work)
                              : perform(
                                  'import',
                                  () => importLibraryWorkInteractive(
                                    context,
                                    ref,
                                    registry,
                                    work,
                                    library: store,
                                  ),
                                ),
                  ),
                ),
              ),
            ),
          ),
          if (showStar)
            WowPressScale(
              enabled: !busy && store != null,
              child: HostActionTheme(
                instanceId: work.instanceId,
                mark: true,
                selected: starred,
                tone: HostActionTone.star,
                child: IconButton(
                  tooltip: starred ? ht('hUnstar398') : ht('hStar68'),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: activity.action(key) == 'star'
                      ? const HostActionProgress()
                      : WowActivationBurst(
                          active: starred,
                          color: starAccent,
                          rotateRadians: 72 * math.pi / 180,
                          particles: true,
                          child: Icon(
                            starred ? Icons.star_rounded : Icons.star_outline,
                            size: 22,
                          ),
                        ),
                  onPressed: busy || store == null
                      ? null
                      : () => perform(
                          'star',
                          () => importLibraryWorkInteractive(
                            context,
                            ref,
                            registry,
                            work,
                            toggleStar: true,
                            library: store,
                          ),
                        ),
                ),
              ),
            ),
          ...trailing,
        ],
      );

      final content = showTray
          ? HostLocalActionTray(label: hostLabel('本机图库'), child: actionsWrap)
          : actionsWrap;

      return HostActionTheme(
        instanceId: work.instanceId,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [content],
        ),
      );
    }

    return store == null
        ? buildActions()
        : ListenableBuilder(
            listenable: store,
            builder: (context, _) => buildActions(),
          );
  }
}
