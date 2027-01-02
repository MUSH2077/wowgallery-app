import '../../core/haptics.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import '../../shared/widgets/wow_motion_kit.dart';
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
  final overlayState = context
      .findAncestorStateOfType<_SourceSwitchOverlayState>();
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
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : WowDesignTokens.standardMotion,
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
        curve: WowDesignTokens.outQuintEnter,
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
                    Icon(Icons.layers_rounded, size: 18, color: tokens.accent),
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
            (s) =>
                s.role == SourcePluginRole.content &&
                directory.failures[s.id] != SourceDirectoryFailure.roleMismatch,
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

/// Edge-docking, draggable floating source-switcher orb with half-tucked idle
/// state and an inline anchored 2D glass switcher popover.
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

class _SourceSwitchOverlayState extends ConsumerState<SourceSwitchOverlay>
    with SingleTickerProviderStateMixin {
  static const double _orbSize = 56.0;
  static const double _tuckOffset = 20.0;

  bool _dockRight = true;
  double _yRatio = 0.68;
  bool _tucked = true;
  bool _dragging = false;
  bool _expanded = false;
  Offset? _dragPos;
  Timer? _idleTimer;
  bool _loadedPrefs = false;
  late final AnimationController _expandCtrl = AnimationController(
    vsync: this,
    duration: WowDesignTokens.standardMotion,
    reverseDuration: WowDesignTokens.standardReverseMotion,
  );

  @override
  void initState() {
    super.initState();
    _scheduleTuck();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _expandCtrl.dispose();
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
    final reduced = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _tucked = false;
      _expanded = true;
    });
    if (reduced) {
      _expandCtrl.value = 1.0;
    } else {
      unawaited(_expandCtrl.forward());
    }
  }

  Future<void> _closePanel() async {
    if (!mounted || !_expanded) return;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      _expandCtrl.value = 0.0;
    } else {
      await _expandCtrl.reverse();
    }
    if (!mounted) return;
    setState(() => _expanded = false);
    _scheduleTuck();
  }

  void _togglePanel() {
    WowHaptics.selectionClick();
    if (_expanded) {
      unawaited(_closePanel());
    } else {
      openPanel();
    }
  }

  Future<void> _renameSource(
    BuildContext context,
    SourceRegistry registry,
    SourceInstance source,
  ) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    final session = registry.browseSessionContext(source.id);
    final nextName = await showWowNameSheet(
      context: context,
      initial: source.name,
      title: isZh ? '展示 / 重命名来源' : 'Source Name',
      label: ht('hInstanceName440'),
      helper: 'Plugin ID · ${source.pluginId}',
    );
    if (!mounted ||
        !context.mounted ||
        nextName == null ||
        nextName == source.name ||
        registry.store.metadata(source.id) == null ||
        registry.browseSessionContext(source.id) != session) {
      return;
    }
    final current = registry.store.find(source.id);
    if (current.name == source.name) {
      await registry.store.save(current.copyWith(name: nextName));
      if (mounted) setState(() {});
    }
  }

  Future<bool> _confirmDeleteSource(
    BuildContext context,
    SourceInstance source,
  ) async {
    final isZh = HostStrings.locale.languageCode == 'zh';
    return showWowConfirmDialog(
      context: context,
      title: isZh ? '删除「${source.name}」？' : 'Remove "${source.name}"?',
      message: isZh
          ? '将移除此来源的配置和导航记录。插件及其他账号会保留。重新添加后需要重新配置。'
          : 'This removes this source’s configuration and navigation state. The plugin and other accounts stay. Set up the source again if you re-add it.',
      confirmLabel: isZh ? '确认删除' : 'Remove',
      destructive: true,
    );
  }

  Widget _buildMainOrbVisual(
    BuildContext context,
    WowDesignTokens tokens,
    Color accentColor, {
    required bool isExpanded,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final orbFill = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.10), tokens.raised)
        : tokens.surface;
    final iconColor = sourceContrast(orbFill, preferred: accentColor);
    final borderColor = isExpanded
        ? iconColor
        : iconColor.withValues(alpha: isDark ? 0.78 : 0.65);
    return Container(
      width: _orbSize,
      height: _orbSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark ? orbFill : tokens.glassFill,
        border: Border.all(color: borderColor, width: isExpanded ? 2.2 : 1.6),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isExpanded ? 0.42 : 0.28),
            blurRadius: isExpanded ? 18 : 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipOval(
        child: widget.instanceId != null
            ? SourceIdentityIcon(
                widget.instanceId!,
                size: _orbSize,
                circular: true,
              )
            : Container(
                color: orbFill,
                alignment: Alignment.center,
                child: Icon(
                  isExpanded ? Icons.close_rounded : Icons.layers_rounded,
                  size: 24,
                  color: iconColor,
                ),
              ),
      ),
    );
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
        ? size.width - _orbSize + (_tucked ? _tuckOffset : -12.0)
        : (_tucked ? -_tuckOffset : 12.0);
    final orbTop = _dragging && _dragPos != null
        ? _dragPos!.dy.clamp(minTop, maxTop)
        : dockedTop;

    final brand = widget.instanceId == null
        ? null
        : ref.watch(sourceBrandingProvider(widget.instanceId!)).asData?.value;
    final accentColor = brand != null
        ? SourceBrandColors.resolve(Theme.of(context), brand).foreground
        : tokens.accent;

    final expandedOrbCenterY = (dockedTop + _orbSize / 2).clamp(
      pad.top + 210.0,
      (size.height - pad.bottom - 220.0).clamp(pad.top + 210.0, size.height),
    );
    final expandedOrbCenterX = _dockRight
        ? size.width - 14.0 - _orbSize / 2
        : 14.0 + _orbSize / 2;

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
              child: AnimatedBuilder(
                animation: _expandCtrl,
                builder: (_, _) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => unawaited(_closePanel()),
                  child: ColoredBox(
                    color: Colors.black.withValues(
                      alpha: 0.44 * _expandCtrl.value,
                    ),
                  ),
                ),
              ),
            ),
          if (_expanded)
            Positioned.fill(
              key: const Key('source_orb_popover_panel'),
              child: _RadialSourceOrbitLayer(
                registry: registry,
                currentInstance: widget.instanceId,
                dockRight: _dockRight,
                hubCenter: Offset(expandedOrbCenterX, expandedOrbCenterY),
                expandAnimation: _expandCtrl,
                reducedMotion: reduced,
                accentColor: accentColor,
                onClose: () => unawaited(_closePanel()),
                onSelectHome: () {
                  final router = GoRouter.of(context);
                  unawaited(_closePanel().then((_) => router.go('/')));
                },
                onSelectSource: (source) {
                  final router = GoRouter.of(context);
                  unawaited(
                    _closePanel().then((_) => router.go(sourcePath(source.id))),
                  );
                },
                onAddSource: () {
                  final router = GoRouter.of(context);
                  unawaited(
                    _closePanel().then((_) async {
                      if (!mounted) return;
                      await _handleSwitchSelection(
                        this.context,
                        router,
                        registry,
                        _SourceSwitchAction.add,
                      );
                    }),
                  );
                },
                onRenameSource: (source) {
                  if (registry == null) return;
                  unawaited(_renameSource(context, registry, source));
                },
                onConfirmDeleteSource: (source) =>
                    _confirmDeleteSource(context, source),
                onDeleteSourceCommitted: (source) async {
                  if (registry == null) return;
                  final deletingCurrent = widget.instanceId == source.id;
                  final router = GoRouter.of(context);
                  await registry.store.remove(source.id);
                  if (deletingCurrent && mounted) {
                    await _closePanel();
                    router.go('/');
                  } else if (mounted) {
                    setState(() {});
                  }
                },
                hubChild: GestureDetector(
                  key: const Key('floating_source_orb_hub'),
                  onTap: () => unawaited(_closePanel()),
                  child: _buildMainOrbVisual(
                    context,
                    tokens,
                    accentColor,
                    isExpanded: true,
                  ),
                ),
              ),
            ),
          if (!keyboardOpen && !_expanded)
            AnimatedPositioned(
              duration: _dragging || reduced
                  ? Duration.zero
                  : WowDesignTokens.standardMotion,
              curve: Curves.easeOutBack,
              left: orbLeft,
              top: orbTop,
              width: _orbSize,
              height: _orbSize,
              child: AnimatedScale(
                duration: reduced ? Duration.zero : WowDesignTokens.fastMotion,
                curve: Curves.easeOutBack,
                scale: _dragging ? 1.10 : 1.0,
                child: AnimatedOpacity(
                  duration: reduced
                      ? Duration.zero
                      : WowDesignTokens.standardMotion,
                  opacity: _tucked ? 0.78 : 0.98,
                  child: Semantics(
                    button: true,
                    label: ht('hSwitchSource379'),
                    child: Tooltip(
                      message: ht('hSwitchSource379'),
                      child: GestureDetector(
                        key: const Key('floating_source_orb'),
                        onTap: _togglePanel,
                        onPanStart: (_) {
                          WowHaptics.selectionClick();
                          _idleTimer?.cancel();
                          setState(() {
                            _dragging = true;
                            _tucked = false;
                            _dragPos = Offset(orbLeft, orbTop);
                          });
                        },
                        onPanUpdate: (details) {
                          setState(() {
                            _dragPos =
                                (_dragPos ?? Offset(orbLeft, orbTop)) +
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
                          WowHaptics.lightImpact();
                          setState(() {
                            _dragging = false;
                            _dragPos = null;
                            _dockRight = nextRight;
                            _yRatio = nextRatio;
                          });
                          _saveDock();
                          _scheduleTuck();
                        },
                        child: _buildMainOrbVisual(
                          context,
                          tokens,
                          accentColor,
                          isExpanded: false,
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

class _RadialOrbitItem {
  const _RadialOrbitItem({
    required this.keyId,
    required this.label,
    required this.onTap,
    this.source,
    this.icon,
    this.selected = false,
  });

  final String keyId;
  final String label;
  final VoidCallback onTap;
  final SourceInstance? source;
  final IconData? icon;
  final bool selected;

  String? get sourceId => source?.id;
}

class _ShatterEntry {
  const _ShatterEntry({
    required this.id,
    required this.center,
    required this.color,
  });

  final String id;
  final Offset center;
  final Color color;
}

class _RadialSourceOrbitLayer extends StatefulWidget {
  const _RadialSourceOrbitLayer({
    required this.registry,
    required this.currentInstance,
    required this.dockRight,
    required this.hubCenter,
    required this.expandAnimation,
    required this.reducedMotion,
    required this.accentColor,
    required this.onClose,
    required this.onSelectHome,
    required this.onSelectSource,
    required this.onAddSource,
    required this.onRenameSource,
    required this.onConfirmDeleteSource,
    required this.onDeleteSourceCommitted,
    required this.hubChild,
  });

  final SourceRegistry? registry;
  final String? currentInstance;
  final bool dockRight;
  final Offset hubCenter;
  final Animation<double> expandAnimation;
  final bool reducedMotion;
  final Color accentColor;
  final VoidCallback onClose;
  final VoidCallback onSelectHome;
  final ValueChanged<SourceInstance> onSelectSource;
  final VoidCallback onAddSource;
  final ValueChanged<SourceInstance> onRenameSource;
  final Future<bool> Function(SourceInstance) onConfirmDeleteSource;
  final Future<void> Function(SourceInstance) onDeleteSourceCommitted;
  final Widget hubChild;

  @override
  State<_RadialSourceOrbitLayer> createState() =>
      _RadialSourceOrbitLayerState();
}

class _RadialSourceOrbitLayerState extends State<_RadialSourceOrbitLayer>
    with SingleTickerProviderStateMixin {
  static const double _satSize = 62.0;
  static const double _hubSize = 56.0;
  static const double _slotWidth = 88.0;
  static const double _slotHeight = 82.0;
  static const int _innerCapacity = 4;
  static const int _outerCapacity = 6;
  static const int _maxPerPage = _innerCapacity + _outerCapacity;

  int _page = 0;
  bool _editMode = false;
  String? _draggingSourceId;
  String? _settlingSourceId;
  Offset? _dragPosition;
  Offset _dragFingerOffset = Offset.zero;
  DateTime? _lastSwapAt;
  Timer? _settleTimer;
  List<String>? _liveOrderIds;
  final Set<String> _shatteringIds = {};
  final List<_ShatterEntry> _shatterBursts = [];

  late final AnimationController _jiggleCtrl = AnimationController(
    vsync: this,
    duration: WowDesignTokens.standardMotion,
  );

  @override
  void dispose() {
    _settleTimer?.cancel();
    _jiggleCtrl.dispose();
    super.dispose();
  }

  void _exitEditMode() {
    if (!_editMode) return;
    _settleTimer?.cancel();
    _jiggleCtrl.stop();
    setState(() {
      _editMode = false;
      _draggingSourceId = null;
      _settlingSourceId = null;
      _dragPosition = null;
      _liveOrderIds = null;
    });
  }

  void _startOrbDrag(
    String sourceId,
    Offset slotCenter,
    Offset globalPosition,
    List<SourceInstance> ordered,
  ) {
    _settleTimer?.cancel();
    if (!_editMode) {
      WowHaptics.mediumImpact();
      if (!widget.reducedMotion) {
        unawaited(_jiggleCtrl.repeat());
      }
    } else {
      WowHaptics.selectionClick();
    }
    final box = context.findRenderObject() as RenderBox?;
    final localFinger = box?.globalToLocal(globalPosition) ?? slotCenter;
    setState(() {
      _editMode = true;
      _settlingSourceId = null;
      _draggingSourceId = sourceId;
      _dragFingerOffset = slotCenter - localFinger;
      _dragPosition = slotCenter;
      _liveOrderIds = ordered.map((s) => s.id).toList();
    });
  }

  void _updateOrbDrag(
    String sourceId,
    Offset globalPosition,
    List<_RadialOrbitItem> visibleItems,
    List<Offset> positions,
  ) {
    if (_draggingSourceId != sourceId) return;
    final box = context.findRenderObject() as RenderBox?;
    final localFinger = box?.globalToLocal(globalPosition);
    if (localFinger == null) return;
    final nextPos = localFinger + _dragFingerOffset;

    final currentVisibleIdx = visibleItems.indexWhere(
      (item) => item.source?.id == sourceId,
    );
    final currentSlotDist = currentVisibleIdx >= 0
        ? (positions[currentVisibleIdx] - nextPos).distance
        : double.infinity;

    var nearestIdx = -1;
    var bestDist = 48.0;
    for (var j = 0; j < visibleItems.length; j++) {
      final other = visibleItems[j].source;
      if (other == null || other.id == sourceId) continue;
      final d = (positions[j] - nextPos).distance;
      // Strict hysteresis margin prevents jittery back-and-forth boundary swaps.
      if (d < bestDist && d < currentSlotDist - 8.0) {
        bestDist = d;
        nearestIdx = j;
      }
    }

    final now = DateTime.now();
    final canSwap =
        _lastSwapAt == null ||
        now.difference(_lastSwapAt!) >= const Duration(milliseconds: 150);

    setState(() {
      _dragPosition = nextPos;
      if (nearestIdx >= 0 && canSwap && _liveOrderIds != null) {
        final targetId = visibleItems[nearestIdx].source!.id;
        final fromOrder = _liveOrderIds!.indexOf(sourceId);
        final toOrder = _liveOrderIds!.indexOf(targetId);
        if (fromOrder >= 0 && toOrder >= 0 && fromOrder != toOrder) {
          _lastSwapAt = now;
          WowHaptics.selectionClick();
          final moved = _liveOrderIds!.removeAt(fromOrder);
          _liveOrderIds!.insert(toOrder, moved);
        }
      }
    });
  }

  void _endOrbDrag(String sourceId) {
    if (_draggingSourceId != sourceId) return;
    final commitIds = _liveOrderIds;
    WowHaptics.lightImpact();
    _settleTimer?.cancel();
    setState(() {
      _draggingSourceId = null;
      _settlingSourceId = sourceId;
      _dragPosition = null;
    });
    _settleTimer = Timer(WowDesignTokens.standardMotion, () {
      if (mounted) setState(() => _settlingSourceId = null);
    });
    if (commitIds != null && widget.registry != null) {
      unawaited(
        widget.registry!.store.saveSwitcherOrder(commitIds).then((_) {
          if (mounted && _draggingSourceId == null) {
            setState(() => _liveOrderIds = null);
          }
        }),
      );
    }
  }

  List<Offset> _computePositions(int count, Size screen, EdgeInsets pad) {
    if (count == 0) return const [];
    final positions = <Offset>[];
    final innerCount = math.min(count, _innerCapacity);
    final outerCount = count - innerCount;

    void placeArc(
      int ringCount,
      double radius,
      double startDeg,
      double endDeg,
    ) {
      for (var i = 0; i < ringCount; i++) {
        final t = ringCount == 1 ? 0.5 : i / (ringCount - 1);
        final deg = startDeg + (endDeg - startDeg) * t;
        final rad = deg * math.pi / 180.0;
        final rawX = widget.hubCenter.dx + math.cos(rad) * radius;
        final rawY = widget.hubCenter.dy + math.sin(rad) * radius;
        final clampedX = rawX.clamp(
          _slotWidth / 2 + 8.0,
          screen.width - _slotWidth / 2 - 8.0,
        );
        final clampedY = rawY.clamp(
          pad.top + _slotHeight / 2 + 12.0,
          screen.height - pad.bottom - _slotHeight / 2 - 14.0,
        );
        positions.add(Offset(clampedX, clampedY));
      }
    }

    if (widget.dockRight) {
      placeArc(innerCount, 116.0, 114.0, 246.0);
      if (outerCount > 0) {
        placeArc(outerCount, 204.0, 100.0, 260.0);
      }
    } else {
      placeArc(innerCount, 116.0, -66.0, 66.0);
      if (outerCount > 0) {
        placeArc(outerCount, 204.0, -80.0, 80.0);
      }
    }
    return positions;
  }

  Future<void> _handleDeleteBadgeTap(
    SourceInstance source,
    Offset center,
  ) async {
    final registry = widget.registry;
    if (registry == null || _shatteringIds.contains(source.id)) return;
    final metadata = registry.store.metadata(source.id);
    if (metadata == null ||
        metadata.pluginId != source.pluginId ||
        metadata.name != source.name) {
      return;
    }
    final session = registry.browseSessionContext(source.id);
    bool current() {
      if (identical(widget.registry, registry) &&
          registry.store.metadata(source.id) == metadata &&
          registry.browseSessionContext(source.id) == session) {
        return true;
      }
      showWowToast(context, ht('hMappingChanged'), tone: WowToastTone.warning);
      return false;
    }

    final confirmed = await widget.onConfirmDeleteSource(source);
    if (!confirmed || !mounted || !current()) return;
    WowHaptics.heavyImpact();
    final burstId = '${source.id}:${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _shatteringIds.add(source.id);
      _shatterBursts.add(
        _ShatterEntry(id: burstId, center: center, color: widget.accentColor),
      );
    });
    await Future<void>.delayed(const Duration(milliseconds: 340));
    if (!mounted) return;
    try {
      if (current()) {
        await widget.onDeleteSourceCommitted(source);
      }
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _shatteringIds.remove(source.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final media = MediaQuery.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';

    return ListenableBuilder(
      listenable: Listenable.merge([
        if (widget.registry != null) widget.registry!.store,
      ]),
      builder: (context, _) {
        final rawSources = widget.registry == null
            ? const <SourceInstance>[]
            : widget.registry!.store.switcherOrder(
                widget.registry!.store.instances
                    .where(
                      (s) =>
                          s.role == SourcePluginRole.content &&
                          s.enabled &&
                          !_shatteringIds.contains(s.id) &&
                          widget.registry!.packages.isEnabled(s.pluginId) &&
                          widget.registry!.packages.matchesInstalledRole(s),
                    )
                    .toList(),
              );

        // Apply live in-flight drag-reorder list so slots swap smoothly.
        final ordered = <SourceInstance>[];
        if (_liveOrderIds != null) {
          final byId = {for (final s in rawSources) s.id: s};
          for (final id in _liveOrderIds!) {
            final item = byId.remove(id);
            if (item != null) ordered.add(item);
          }
          ordered.addAll(byId.values);
        } else {
          ordered.addAll(rawSources);
        }

        final allItems = <_RadialOrbitItem>[
          if (widget.currentInstance != null)
            _RadialOrbitItem(
              keyId: 'home',
              label: isZh ? '首页' : 'Home',
              icon: Icons.home_rounded,
              onTap: widget.onSelectHome,
            ),
          for (final source in ordered)
            _RadialOrbitItem(
              keyId: 'src:${source.id}',
              label: source.name,
              source: source,
              selected: source.id == widget.currentInstance,
              onTap: () {
                if (_editMode) {
                  widget.onRenameSource(source);
                } else {
                  widget.onSelectSource(source);
                }
              },
            ),
          if (widget.registry != null)
            _RadialOrbitItem(
              keyId: 'add',
              label: isZh ? '添加' : 'Add',
              icon: Icons.add_rounded,
              onTap: widget.onAddSource,
            ),
        ];

        final List<_RadialOrbitItem> visibleItems;
        if (allItems.length <= _maxPerPage) {
          visibleItems = allItems;
        } else {
          const perPage = _maxPerPage - 1;
          final totalPages = (allItems.length / perPage).ceil();
          final safePage = _page % totalPages;
          final start = safePage * perPage;
          final end = math.min(start + perPage, allItems.length);
          visibleItems = [
            ...allItems.sublist(start, end),
            _RadialOrbitItem(
              keyId: 'more',
              label: '${safePage + 1}/$totalPages',
              icon: Icons.sync_rounded,
              onTap: () {
                WowHaptics.selectionClick();
                setState(() => _page = (safePage + 1) % totalPages);
              },
            ),
          ];
        }

        final positions = _computePositions(
          visibleItems.length,
          media.size,
          media.padding,
        );

        final expandCurve = CurvedAnimation(
          parent: widget.expandAnimation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );

        Widget buildSatelliteSlot(int i, double t, double safeOpacity) {
          final item = visibleItems[i];
          final source = item.source;
          final isDraggingThis =
              source != null && _draggingSourceId == source.id;
          final isSettlingThis =
              source != null && _settlingSourceId == source.id;
          final slotCenter = positions[i];
          final animatedCenter = isDraggingThis && _dragPosition != null
              ? _dragPosition!
              : Offset(
                  widget.hubCenter.dx +
                      (slotCenter.dx - widget.hubCenter.dx) * t,
                  widget.hubCenter.dy +
                      (slotCenter.dy - widget.hubCenter.dy) * t,
                );

          final satWidget = _RadialSatelliteButton(
            item: item,
            size: _satSize,
            tokens: tokens,
            accentColor: widget.accentColor,
            editing: _editMode && source != null,
            lifted: isDraggingThis,
            jiggleAnimation: _jiggleCtrl,
            phase: i * 0.7,
            onLongPressStart: source == null
                ? null
                : (details) => _startOrbDrag(
                    source.id,
                    slotCenter,
                    details.globalPosition,
                    ordered,
                  ),
            onLongPressMoveUpdate: source == null
                ? null
                : (details) => _updateOrbDrag(
                    source.id,
                    details.globalPosition,
                    visibleItems,
                    positions,
                  ),
            onLongPressEnd: source == null
                ? null
                : (_) => _endOrbDrag(source.id),
            onDelete: source == null
                ? null
                : () => _handleDeleteBadgeTap(source, slotCenter),
            onPanStart: !_editMode || source == null
                ? null
                : (details) => _startOrbDrag(
                    source.id,
                    slotCenter,
                    details.globalPosition,
                    ordered,
                  ),
            onPanUpdate: !_editMode || source == null
                ? null
                : (details) => _updateOrbDrag(
                    source.id,
                    details.globalPosition,
                    visibleItems,
                    positions,
                  ),
            onPanEnd: !_editMode || source == null
                ? null
                : (_) => _endOrbDrag(source.id),
          );

          final posDuration =
              isDraggingThis ||
                  widget.reducedMotion ||
                  widget.expandAnimation.isAnimating
              ? Duration.zero
              : WowDesignTokens.standardReverseMotion;
          final posCurve = isSettlingThis
              ? Curves.easeOutBack
              : WowDesignTokens.outQuintEnter;

          return AnimatedPositioned(
            key: ValueKey('radial-pos:${item.keyId}'),
            duration: posDuration,
            curve: posCurve,
            left: animatedCenter.dx - _slotWidth / 2,
            top: animatedCenter.dy - _slotHeight / 2,
            width: _slotWidth,
            height: _slotHeight,
            child: Opacity(
              opacity: safeOpacity,
              child: AnimatedScale(
                duration: widget.reducedMotion
                    ? Duration.zero
                    : WowDesignTokens.fastMotion,
                curve: Curves.easeOutBack,
                scale:
                    (0.55 + 0.45 * safeOpacity) * (isDraggingThis ? 1.16 : 1.0),
                child: satWidget,
              ),
            ),
          );
        }

        return AnimatedBuilder(
          animation: expandCurve,
          builder: (context, _) {
            final t = expandCurve.value;
            final safeOpacity = widget.expandAnimation.value.clamp(0.0, 1.0);
            final draggedIdx = _draggingSourceId == null
                ? -1
                : visibleItems.indexWhere(
                    (it) => it.source?.id == _draggingSourceId,
                  );

            return Stack(
              children: [
                if (_editMode)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _exitEditMode,
                    ),
                  ),
                if (_editMode)
                  Positioned(
                    top: media.padding.top + 16,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Material(
                        color: const Color(0xD814171E),
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                isZh
                                    ? '按住拖动圆球换位 · 点 × 删除 · 点名称编辑'
                                    : 'Hold & drag to reorder · Tap × to delete',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                key: const ValueKey('radial-edit-done'),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                                onPressed: _exitEditMode,
                                child: Text(isZh ? '完成' : 'Done'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                // Soft magnetic landing halo indicating where the lifted orb will snap
                if (draggedIdx >= 0 && draggedIdx < positions.length)
                  AnimatedPositioned(
                    key: const ValueKey('radial-magnetic-halo'),
                    duration: widget.reducedMotion
                        ? Duration.zero
                        : WowDesignTokens.standardMotion,
                    curve: WowDesignTokens.outQuintEnter,
                    left: positions[draggedIdx].dx - (_satSize + 8) / 2,
                    top: positions[draggedIdx].dy - _slotHeight / 2 - 2,
                    width: _satSize + 8,
                    height: _satSize + 8,
                    child: IgnorePointer(
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.accentColor.withValues(alpha: 0.14),
                          border: Border.all(
                            color: widget.accentColor.withValues(alpha: 0.72),
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                  ),
                // Render non-dragged satellites first so the lifted orb always floats on top
                for (var i = 0; i < visibleItems.length; i++)
                  if (i != draggedIdx) buildSatelliteSlot(i, t, safeOpacity),
                for (final burst in _shatterBursts)
                  Positioned(
                    key: ValueKey('shatter:${burst.id}'),
                    left: burst.center.dx - 48,
                    top: burst.center.dy - 48,
                    child: WowShatterBurst(
                      color: burst.color,
                      size: 96,
                      onCompleted: () {
                        if (mounted) {
                          setState(
                            () => _shatterBursts.removeWhere(
                              (b) => b.id == burst.id,
                            ),
                          );
                        }
                      },
                    ),
                  ),
                Positioned(
                  left: widget.hubCenter.dx - _hubSize / 2,
                  top: widget.hubCenter.dy - _hubSize / 2,
                  width: _hubSize,
                  height: _hubSize,
                  child: widget.hubChild,
                ),
                // Render the currently lifted/dragged orb LAST so it sits above every other orb
                if (draggedIdx >= 0)
                  buildSatelliteSlot(draggedIdx, t, safeOpacity),
              ],
            );
          },
        );
      },
    );
  }
}

class _RadialSatelliteButton extends StatelessWidget {
  const _RadialSatelliteButton({
    required this.item,
    required this.size,
    required this.tokens,
    required this.accentColor,
    required this.editing,
    required this.lifted,
    required this.jiggleAnimation,
    required this.phase,
    this.onLongPressStart,
    this.onLongPressMoveUpdate,
    this.onLongPressEnd,
    this.onDelete,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
  });

  final _RadialOrbitItem item;
  final double size;
  final WowDesignTokens tokens;
  final Color accentColor;
  final bool editing;
  final bool lifted;
  final Animation<double> jiggleAnimation;
  final double phase;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressMoveUpdateCallback? onLongPressMoveUpdate;
  final GestureLongPressEndCallback? onLongPressEnd;
  final VoidCallback? onDelete;
  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAction = item.sourceId == null;
    final orbFill = isDark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: isAction ? 0.14 : 0.08),
            tokens.raised,
          )
        : tokens.surface;
    final iconColor = sourceContrast(orbFill, preferred: accentColor);
    final borderColor = lifted || item.selected
        ? iconColor
        : isDark
        ? Colors.white.withValues(alpha: isAction ? 0.42 : 0.32)
        : tokens.border;
    final orbCircle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: orbFill,
        border: Border.all(
          color: borderColor,
          width: lifted ? 2.8 : (item.selected ? 2.2 : 1.4),
        ),
        boxShadow: [
          BoxShadow(
            color: lifted
                ? iconColor.withValues(alpha: 0.34)
                : Colors.black.withValues(alpha: isDark ? 0.48 : 0.32),
            blurRadius: lifted ? 24 : 14,
            spreadRadius: lifted ? 2 : 0,
            offset: Offset(0, lifted ? 8 : 4),
          ),
        ],
      ),
      child: ClipOval(
        child: item.sourceId != null
            ? SourceIdentityIcon(item.sourceId!, size: size, circular: true)
            : Center(
                child: Icon(
                  item.icon ?? Icons.extension_outlined,
                  size: 26,
                  color: iconColor,
                ),
              ),
      ),
    );

    return GestureDetector(
      key: ValueKey('radial-orb:${item.keyId}'),
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      onLongPressStart: onLongPressStart,
      onLongPressMoveUpdate: onLongPressMoveUpdate,
      onLongPressEnd: onLongPressEnd,
      onPanStart: onPanStart,
      onPanUpdate: onPanUpdate,
      onPanEnd: onPanEnd,
      child: Stack(
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        children: [
          WowJiggleDeleteBadge(
            editing: editing && !lifted,
            jiggleAnimation: jiggleAnimation,
            phase: phase,
            deleteKey: item.sourceId == null
                ? null
                : ValueKey('radial-delete:${item.sourceId}'),
            onDelete: onDelete,
            child: orbCircle,
          ),
          // Perimeter-hugging name pill tucked along the lower rim of the circle
          Positioned(
            top: size - 8,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 82),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xEB222834)
                      : const Color(0xE0141820),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: lifted || item.selected
                        ? iconColor.withValues(alpha: 0.85)
                        : Colors.white.withValues(alpha: isDark ? 0.30 : 0.18),
                    width: 0.9,
                  ),
                ),
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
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
