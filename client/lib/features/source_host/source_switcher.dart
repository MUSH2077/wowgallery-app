import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import '../../core/preference_store.dart';
import '../../core/visual_quality_tier.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/shaders/wow_2d_shaders.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart' hide WowGlassSurface;
import '../../shared/widgets/wow_toast.dart';
import 'source_branding.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';

const String _kOrbDockRightPrefKey = 'wowgallery_source_orb_right_v1';
const String _kOrbDockYPrefKey = 'wowgallery_source_orb_y_v1';

enum _SourceSwitchAction { home, add, plugins }

/// Opens the inline floating source-switcher orb popover when inside a
/// [SourceSwitchOverlay], or falls back to a compact anchored dialog card
/// (replacing the legacy full-height bottom sheet modal).
Future<void> showSourceSwitcher(
  BuildContext context,
  SourceRegistry? registry, {
  String? currentInstance,
}) async {
  final overlayState = context.findAncestorStateOfType<_SourceSwitchOverlayState>();
  if (overlayState != null) {
    overlayState.openPanel();
    return;
  }
  HostStrings.bind(context);
  final router = GoRouter.of(context);
  final selection = await showGeneralDialog<Object>(
    context: context,
    barrierDismissible: true,
    barrierLabel: ht('hSwitchSource379'),
    barrierColor: Colors.black.withValues(alpha: 0.28),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (dialogContext, _, _) => Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 16),
        child: Material(
          color: Colors.transparent,
          child: _FloatingSourcePanelCard(
            registry: registry,
            currentInstance: currentInstance,
            onClose: () => Navigator.of(dialogContext).pop(),
            onAction: (action) => Navigator.of(dialogContext).pop(action),
            onSelectSource: (id) => Navigator.of(dialogContext).pop(id),
            onSelectPackage: (pkg) => Navigator.of(dialogContext).pop(pkg),
            onOpenSettings: (source) {
              Navigator.of(dialogContext).pop();
              router.go('${sourcePath(source.id)}/settings');
            },
          ),
        ),
      ),
    ),
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          alignment: Alignment.centerRight,
          child: child,
        ),
      );
    },
  );
  if (!context.mounted || selection == null) return;
  await _handleSwitchSelection(context, router, registry, selection);
}

Future<void> _handleSwitchSelection(
  BuildContext context,
  GoRouter router,
  SourceRegistry? registry,
  Object selection,
) async {
  if (selection == _SourceSwitchAction.home) {
    router.go('/');
  } else if (selection == _SourceSwitchAction.plugins) {
    router.push('/plugins');
  } else if (selection is String) {
    router.go(sourcePath(selection));
  } else if (selection is SourcePackage && registry != null) {
    await _addSourceInstance(context, registry, selected: selection);
  } else if (selection == _SourceSwitchAction.add && registry != null) {
    await _addSourceInstance(context, registry);
  }
}

class _FloatingSourcePanelCard extends StatelessWidget {
  const _FloatingSourcePanelCard({
    required this.registry,
    required this.currentInstance,
    required this.onClose,
    required this.onAction,
    required this.onSelectSource,
    required this.onSelectPackage,
    required this.onOpenSettings,
  });

  final SourceRegistry? registry;
  final String? currentInstance;
  final VoidCallback onClose;
  final ValueChanged<_SourceSwitchAction> onAction;
  final ValueChanged<String> onSelectSource;
  final ValueChanged<SourcePackage> onSelectPackage;
  final ValueChanged<SourceInstance> onOpenSettings;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final size = MediaQuery.sizeOf(context);
    final maxWidth = (size.width - 32).clamp(240.0, 304.0);
    final maxHeight = (size.height * 0.58).clamp(240.0, 460.0);

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
      child: WowGlassSurface(
        key: const Key('source_orb_popover_panel'),
        tier: VisualQualityTier.tier1Balanced,
        borderRadius: BorderRadius.circular(22),
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: ListenableBuilder(
          listenable: Listenable.merge([if (registry != null) registry!.store]),
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 6, 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.layers_rounded,
                      size: 18,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        ht('hSwitchSource379'),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      tooltip: ht('hCloseViewer223'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (currentInstance != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
                  child: Material(
                    color: tokens.subtle.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      key: const Key('source_orb_home_tile'),
                      dense: true,
                      leading: const Icon(Icons.home_outlined, size: 20),
                      title: Text(ht('hReturnHome196')),
                      subtitle: Text(
                        ht('hMixedImages255'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: tokens.muted,
                        size: 18,
                      ),
                      onTap: () => onAction(_SourceSwitchAction.home),
                    ),
                  ),
                ),
              Flexible(
                child: registry == null
                    ? const SizedBox(height: 48)
                    : StreamBuilder<int>(
                        stream: registry!.packages.activationChanges,
                        builder: (_, _) => _ContentSourceInstances(
                          registry!,
                          currentInstance,
                          compact: true,
                          select: (source) => onSelectSource(source.id),
                          settings: onOpenSettings,
                          footer: _UnconfiguredSources(
                            registry: registry!,
                            compact: true,
                            onSelected: onSelectPackage,
                          ),
                        ),
                      ),
              ),
              if (registry != null) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(0, 40),
                          ),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(
                            ht('hAddSourceInstance484'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => onAction(_SourceSwitchAction.add),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.outlined(
                        tooltip: ht('hPluginsAndRepositories103'),
                        icon: const Icon(Icons.extension_outlined, size: 18),
                        onPressed: () => onAction(_SourceSwitchAction.plugins),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ContentSourceInstances extends StatefulWidget {
  const _ContentSourceInstances(
    this.registry,
    this.current, {
    required this.select,
    required this.settings,
    required this.footer,
    this.compact = false,
  });
  final SourceRegistry registry;
  final String? current;
  final ValueChanged<SourceInstance> select, settings;
  final Widget footer;
  final bool compact;

  @override
  State<_ContentSourceInstances> createState() =>
      _ContentSourceInstancesState();
}

class _ContentSourceInstancesState extends State<_ContentSourceInstances> {
  List<Object>? _bindings;
  Future<SourceInstanceDirectory>? _directory;
  bool _saving = false;

  Future<void> _reorder(List<SourceInstance> sources, int from, int to) async {
    if (_saving || from == to) return;
    final ids = sources.map((source) => source.id).toList();
    ids.insert(to, ids.removeAt(from));
    setState(() => _saving = true);
    try {
      await widget.registry.store.saveSwitcherOrder(ids);
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final registry = widget.registry;
    final instances = registry.store.instances;
    final bindings = <Object>[
      registry,
      registry.packages.activationRevision,
      for (final source in instances)
        (source.id, source.name, source.pluginId, source.role, source.enabled),
    ];
    if (!listEquals(bindings, _bindings)) {
      _bindings = bindings;
      _directory = SourceInstanceDirectory.resolve(
        instances,
        registry.packages.inspect,
      );
    }
    return FutureBuilder<SourceInstanceDirectory>(
      future: _directory,
      builder: (context, snapshot) {
        if (snapshot.hasError) return SourceFailure(snapshot.error!);
        if (snapshot.connectionState != ConnectionState.done ||
            !snapshot.hasData) {
          return const Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(),
          );
        }
        final directory = snapshot.data!;
        final sources = registry.store.switcherOrder([
          ...directory.content,
          ...directory.unavailable.where(
            (s) => s.role == SourcePluginRole.content,
          ),
        ]);
        final padH = widget.compact ? 10.0 : WowDesignTokens.space16;
        return ReorderableListView.builder(
          shrinkWrap: widget.compact,
          padding: const EdgeInsets.symmetric(vertical: 4),
          buildDefaultDragHandles: false,
          onReorderItem: (from, to) => _reorder(sources, from, to),
          footer: widget.footer,
          itemCount: sources.length,
          itemBuilder: (context, index) {
            final source = sources[index];
            final available =
                !directory.failures.containsKey(source.id) &&
                source.enabled &&
                registry.packages.isEnabled(source.pluginId);
            final isCurrent = source.id == widget.current;
            final tokens = WowDesignTokens.of(context);
            return ReorderableDelayedDragStartListener(
              key: ValueKey(source.id),
              index: index,
              enabled: !_saving,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: padH, vertical: 3),
                child: Material(
                  color: isCurrent
                      ? Color.alphaBlend(
                          tokens.accent.withValues(alpha: 0.12),
                          tokens.surface,
                        )
                      : tokens.surface.withValues(alpha: 0.82),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: isCurrent
                          ? tokens.accent.withValues(alpha: 0.5)
                          : tokens.border.withValues(alpha: 0.45),
                      width: isCurrent ? 1.0 : 0.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    dense: widget.compact,
                    contentPadding: const EdgeInsets.only(left: 10, right: 4),
                    leading: SourceIdentityIcon(source.id, size: 24),
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: isCurrent
                                ? const TextStyle(fontWeight: FontWeight.w600)
                                : null,
                          ),
                        ),
                        if (isCurrent) ...[
                          const SizedBox(width: 6),
                          WowStatusBadge(
                            label: ht('hCurrentSource156'),
                            color: tokens.accent,
                          ),
                        ],
                      ],
                    ),
                    subtitle: !available
                        ? Text(
                            ht('hDisabledConfigurationAndDownloadsRetained583'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    enabled: available,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 18,
                          tooltip: ht('hSourceSettings310'),
                          icon: const Icon(Icons.tune),
                          onPressed: () => widget.settings(source),
                        ),
                        const ExcludeSemantics(
                          child: Padding(
                            padding: EdgeInsets.only(right: 4),
                            child: Icon(Icons.drag_handle, size: 18),
                          ),
                        ),
                      ],
                    ),
                    onTap: () => widget.select(source),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

Future<List<SourcePackage>> _availablePackages(
  SourceRegistry registry, {
  Set<String> exclude = const {},
}) async {
  final packages = <SourcePackage>[];
  for (final id in registry.packages.pluginIds) {
    if (exclude.contains(id) || !registry.packages.isEnabled(id)) continue;
    final package = await registry.packages.inspect(id);
    if (package != null && package.manifest.role == SourcePluginRole.content) {
      packages.add(package);
    }
  }
  return packages;
}

class _UnconfiguredSources extends StatefulWidget {
  const _UnconfiguredSources({
    required this.registry,
    required this.onSelected,
    this.compact = false,
  });
  final SourceRegistry registry;
  final ValueChanged<SourcePackage> onSelected;
  final bool compact;
  @override
  State<_UnconfiguredSources> createState() => _UnconfiguredSourcesState();
}

class _UnconfiguredSourcesState extends State<_UnconfiguredSources> {
  Future<List<SourcePackage>>? _packages;
  Set<String>? _configured;
  int? _revision;

  @override
  Widget build(BuildContext context) {
    final registry = widget.registry;
    final configured = {
      for (final source in registry.store.instances) source.pluginId,
    };
    final revision = registry.packages.activationRevision;
    if (_packages == null ||
        _revision != revision ||
        !setEquals(_configured, configured)) {
      _configured = configured;
      _revision = revision;
      _packages = _availablePackages(registry, exclude: configured);
    }
    return FutureBuilder<List<SourcePackage>>(
      future: _packages,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        if (state.hasError) {
          return SourceFailure(
            state.error!,
            retry: () => setState(() => _packages = null),
          );
        }
        final list = state.data ?? <SourcePackage>[];
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 10 : WowDesignTokens.space16,
            vertical: 6,
          ),
          child: Column(
            children: [
              for (final package in list)
                if (registry.packages.isEnabled(package.manifest.id))
                  WowSurfaceCard(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      dense: widget.compact,
                      leading: SourceIdentityIcon.branding(
                        package.manifest.branding,
                        size: 22,
                      ),
                      title: Text(
                        package.manifest.nameFor(
                          uiLocaleCode(HostStrings.locale),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(ht('hAddSourceInstance484')),
                      trailing: const Icon(Icons.add_rounded, size: 18),
                      onTap: () => widget.onSelected(package),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> _addSourceInstance(
  BuildContext context,
  SourceRegistry registry, {
  SourcePackage? selected,
}) async {
  final route = ModalRoute.of(context);
  final router = GoRouter.of(context);
  final location = router.state.uri;
  try {
    final packages = selected == null
        ? await _availablePackages(registry)
        : null;
    if (!context.mounted ||
        route?.isCurrent == false ||
        router.state.uri != location) {
      return;
    }
    selected ??= await showWowActionSheet<SourcePackage>(
      context: context,
      builder: (sheet) => WowActionSheet(
        title: ht('hAddSourceInstance484'),
        header: Text(
          ht('hEachInstanceStoresItsAccountServerAnd345'),
          style: Theme.of(sheet).textTheme.bodySmall?.copyWith(
            color: WowDesignTokens.of(sheet).muted,
          ),
        ),
        sections: [
          WowActionSection(
            children: [
              for (final package in packages!)
                ListTile(
                  leading: SourceIdentityIcon.branding(
                    package.manifest.branding,
                  ),
                  title: Text(
                    package.manifest.nameFor(uiLocaleCode(HostStrings.locale)),
                  ),
                  trailing: const Icon(Icons.add_rounded, size: 20),
                  onTap: () => Navigator.pop(sheet, package),
                ),
            ],
          ),
          WowActionSection(
            children: [
              ListTile(
                leading: const Icon(Icons.extension_outlined),
                title: Text(ht('hPluginsAndRepositories103')),
                trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                onTap: () {
                  Navigator.pop(sheet);
                  router.push('/plugins');
                },
              ),
            ],
          ),
        ],
      ),
    );
    if (selected == null ||
        !registry.packages.isEnabled(selected.manifest.id) ||
        !context.mounted ||
        route?.isCurrent == false ||
        router.state.uri != location) {
      return;
    }
    final instance = await registry.store.add(
      selected.manifest.id,
      selected.manifest.nameFor(uiLocaleCode(HostStrings.locale)),
    );
    if (context.mounted &&
        route?.isCurrent != false &&
        router.state.uri == location) {
      context.go('${sourcePath(instance.id)}/settings');
    }
  } catch (error) {
    if (context.mounted &&
        route?.isCurrent != false &&
        router.state.uri == location) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

class HostSourceSwitchButton extends ConsumerWidget {
  const HostSourceSwitchButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final registry = ref.watch(sourceRegistryProvider).asData?.value;
    final tokens = WowDesignTokens.of(context);
    return Material(
      color: tokens.subtle,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
        side: BorderSide(color: tokens.border, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: ht('hSwitchSource379'),
        icon: const Icon(Icons.swap_horiz),
        onPressed: registry == null
            ? null
            : () => showSourceSwitcher(context, registry),
      ),
    );
  }
}

/// Edge-docking, draggable floating source-switcher orb with half-tucked idle
/// state and an inline anchored 2D glass switcher popover (T-21).
///
/// Replaces the legacy fixed top-left bar overlay so pages no longer need to
/// reserve AppBar leading space or 56dp top bands.
class SourceSwitchOverlay extends ConsumerStatefulWidget {
  const SourceSwitchOverlay({required this.child, this.instanceId, super.key});

  final Widget child;
  final String? instanceId;

  // Kept as zero so no scaffold or immersive view reserves top-left dead space.
  static const inset = 0.0;
  static const top = 0.0;
  static const height = 0.0;
  static double widthFor(String? id) => 0.0;

  @override
  ConsumerState<SourceSwitchOverlay> createState() =>
      _SourceSwitchOverlayState();
}

class _SourceSwitchOverlayState extends ConsumerState<SourceSwitchOverlay> {
  static const double _orbSize = 48.0;
  static const double _tuckOffset = 18.0;

  bool _dockRight = true;
  double _yRatio = 0.68;
  bool _tucked = true;
  bool _dragging = false;
  bool _expanded = false;
  Offset? _dragPos;
  Timer? _idleTimer;
  bool _loadedPrefs = false;

  @override
  void initState() {
    super.initState();
    _scheduleTuck();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  void _ensurePrefsLoaded() {
    if (_loadedPrefs) return;
    _loadedPrefs = true;
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      _dockRight = prefs.getBool(_kOrbDockRightPrefKey) ?? true;
      _yRatio = (prefs.getDouble(_kOrbDockYPrefKey) ?? 0.68).clamp(0.15, 0.85);
    } catch (_) {
      // Isolated widget tests may omit sharedPreferencesProvider override.
    }
  }

  void _saveDock() {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      unawaited(prefs.setBool(_kOrbDockRightPrefKey, _dockRight));
      unawaited(prefs.setDouble(_kOrbDockYPrefKey, _yRatio));
    } catch (_) {}
  }

  void _scheduleTuck() {
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_expanded && !_dragging && !_tucked) {
        setState(() => _tucked = true);
      }
    });
  }

  void openPanel() {
    if (!mounted) return;
    _idleTimer?.cancel();
    setState(() {
      _tucked = false;
      _expanded = true;
    });
  }

  void _closePanel() {
    if (!mounted || !_expanded) return;
    setState(() => _expanded = false);
    _scheduleTuck();
  }

  void _togglePanel() {
    HapticFeedback.selectionClick();
    if (_expanded) {
      _closePanel();
    } else {
      openPanel();
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    _ensurePrefsLoaded();
    final registry = ref.watch(sourceRegistryProvider).asData?.value;
    final tokens = WowDesignTokens.of(context);
    final media = MediaQuery.of(context);
    final size = media.size;
    final pad = media.padding;
    final keyboardOpen = media.viewInsets.bottom > 80;
    final reduced = MediaQuery.disableAnimationsOf(context);

    final minTop = pad.top + 64.0;
    final maxTop = (size.height - pad.bottom - _orbSize - 76.0).clamp(
      minTop,
      size.height - _orbSize,
    );
    final dockedTop = (size.height * _yRatio).clamp(minTop, maxTop);
    final orbLeft = _dragging && _dragPos != null
        ? _dragPos!.dx.clamp(4.0, size.width - _orbSize - 4.0)
        : _dockRight
        ? size.width - _orbSize + (_tucked ? _tuckOffset : -10.0)
        : (_tucked ? -_tuckOffset : 10.0);
    final orbTop = _dragging && _dragPos != null
        ? _dragPos!.dy.clamp(minTop, maxTop)
        : dockedTop;

    final brand = widget.instanceId == null
        ? null
        : ref.watch(sourceBrandingProvider(widget.instanceId!)).asData?.value;
    final accentColor = brand != null
        ? SourceBrandColors.resolve(Theme.of(context), brand).background
        : tokens.accent;

    final panelMaxHeight = (size.height * 0.56).clamp(240.0, 440.0);
    final panelMinTop = pad.top + 16.0;
    final panelMaxTop = (size.height - pad.bottom - panelMaxHeight - 24.0)
        .clamp(panelMinTop, size.height);
    final panelTop = (dockedTop - panelMaxHeight * 0.45).clamp(
      panelMinTop,
      panelMaxTop,
    );

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification &&
            !_expanded &&
            !_dragging &&
            !_tucked) {
          setState(() => _tucked = true);
        }
        return false;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_expanded)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closePanel,
                child: AnimatedContainer(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  color: Colors.black.withValues(alpha: 0.28),
                ),
              ),
            ),
          if (_expanded)
            Positioned(
              top: panelTop,
              left: _dockRight ? null : 14,
              right: _dockRight ? 14 : null,
              child: Material(
                color: Colors.transparent,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.92, end: 1.0),
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  builder: (context, scale, child) => Transform.scale(
                    scale: scale,
                    alignment: _dockRight
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: child,
                  ),
                  child: _FloatingSourcePanelCard(
                    registry: registry,
                    currentInstance: widget.instanceId,
                    onClose: _closePanel,
                    onAction: (action) {
                      final router = GoRouter.of(context);
                      _closePanel();
                      unawaited(
                        _handleSwitchSelection(
                          context,
                          router,
                          registry,
                          action,
                        ),
                      );
                    },
                    onSelectSource: (id) {
                      final router = GoRouter.of(context);
                      _closePanel();
                      router.go(sourcePath(id));
                    },
                    onSelectPackage: (pkg) {
                      final router = GoRouter.of(context);
                      _closePanel();
                      unawaited(
                        _handleSwitchSelection(context, router, registry, pkg),
                      );
                    },
                    onOpenSettings: (source) {
                      final router = GoRouter.of(context);
                      _closePanel();
                      router.go('${sourcePath(source.id)}/settings');
                    },
                  ),
                ),
              ),
            ),
          if (!keyboardOpen && !_expanded)
            AnimatedPositioned(
              duration: _dragging || reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              curve: Curves.easeOutBack,
              left: orbLeft,
              top: orbTop,
              width: _orbSize,
              height: _orbSize,
              child: AnimatedOpacity(
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                opacity: _tucked ? 0.72 : 0.98,
                child: Semantics(
                  button: true,
                  label: ht('hSwitchSource379'),
                  child: Tooltip(
                    message: ht('hSwitchSource379'),
                    child: GestureDetector(
                      key: const Key('floating_source_orb'),
                      onTap: _togglePanel,
                      onPanStart: (_) {
                        _idleTimer?.cancel();
                        setState(() {
                          _dragging = true;
                          _tucked = false;
                          _dragPos = Offset(orbLeft, orbTop);
                        });
                      },
                      onPanUpdate: (details) {
                        setState(() {
                          _dragPos = (_dragPos ?? Offset(orbLeft, orbTop)) +
                              details.delta;
                        });
                      },
                      onPanEnd: (_) {
                        final current = _dragPos ?? Offset(orbLeft, orbTop);
                        final nextRight =
                            current.dx + (_orbSize / 2) >= size.width / 2;
                        final nextRatio = (current.dy / size.height).clamp(
                          0.15,
                          0.85,
                        );
                        setState(() {
                          _dragging = false;
                          _dragPos = null;
                          _dockRight = nextRight;
                          _yRatio = nextRatio;
                        });
                        _saveDock();
                        _scheduleTuck();
                      },
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.glassFill,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: accentColor.withValues(alpha: 0.55),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Center(
                          child: widget.instanceId != null
                              ? SourceIdentityIcon(widget.instanceId!, size: 24)
                              : Icon(
                                  Icons.layers_rounded,
                                  size: 22,
                                  color: accentColor,
                                ),
                        ),
                      ),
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
