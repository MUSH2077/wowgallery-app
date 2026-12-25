import 'dart:async';
import 'dart:math' as math;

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
  static const double _orbSize = 50.0;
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

  Future<void> _onSatelliteLongPress(
    BuildContext context,
    SourceRegistry registry,
    List<SourceInstance> ordered,
    int index,
  ) async {
    final source = ordered[index];
    HapticFeedback.mediumImpact();
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final router = GoRouter.of(context);
    final action = await showWowActionSheet<String>(
      context: context,
      builder: (sheet) => WowActionSheet(
        title: source.name,
        sections: [
          WowActionSection(
            children: [
              ListTile(
                leading: SourceIdentityIcon(
                  source.id,
                  size: 32,
                  circular: true,
                ),
                title: Text(source.name),
                subtitle: Text(
                  isZh
                      ? '插件：${source.pluginId}'
                      : 'Plugin: ${source.pluginId}',
                ),
                trailing: TextButton(
                  onPressed: () => Navigator.pop(sheet, 'rename'),
                  child: Text(isZh ? '重命名' : 'Rename'),
                ),
              ),
              if (index > 0)
                ListTile(
                  leading: const Icon(Icons.arrow_upward_rounded),
                  title: Text(isZh ? '向前换位' : 'Move earlier'),
                  onTap: () => Navigator.pop(sheet, 'move_prev'),
                ),
              if (index < ordered.length - 1)
                ListTile(
                  leading: const Icon(Icons.arrow_downward_rounded),
                  title: Text(isZh ? '向后换位' : 'Move later'),
                  onTap: () => Navigator.pop(sheet, 'move_next'),
                ),
              ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: Text(ht('hSourceSettings310')),
                onTap: () => Navigator.pop(sheet, 'settings'),
              ),
            ],
          ),
          WowActionSection(
            destructive: true,
            children: [
              ListTile(
                leading: Icon(Icons.delete_outline, color: tokens.danger),
                title: Text(
                  isZh ? '删除此来源实例' : 'Remove source instance',
                  style: TextStyle(color: tokens.danger),
                ),
                onTap: () => Navigator.pop(sheet, 'delete'),
              ),
            ],
          ),
        ],
      ),
    );
    if (!mounted || !context.mounted || action == null) return;
    if (action == 'settings') {
      _closePanel();
      router.go('${sourcePath(source.id)}/settings');
      return;
    }
    if (action == 'move_prev' || action == 'move_next') {
      final ids = ordered.map((s) => s.id).toList();
      final target = action == 'move_prev' ? index - 1 : index + 1;
      if (target >= 0 && target < ids.length) {
        final item = ids.removeAt(index);
        ids.insert(target, item);
        await registry.store.saveSwitcherOrder(ids);
        if (mounted) setState(() {});
      }
      return;
    }
    if (action == 'rename') {
      final controller = TextEditingController(text: source.name);
      final nextName = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(isZh ? '重命名来源' : 'Rename source'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: ht('hInstanceName440'),
            ),
            onSubmitted: (value) => Navigator.pop(dialog, value.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(ht('hCancel393')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, controller.text.trim()),
              child: Text(ht('hSave44')),
            ),
          ],
        ),
      );
      controller.dispose();
      if (nextName != null && nextName.isNotEmpty && nextName != source.name) {
        await registry.store.save(source.copyWith(name: nextName));
        if (mounted) setState(() {});
      }
      return;
    }
    if (action == 'delete') {
      final confirmed = await showWowConfirmDialog(
        context: context,
        title: isZh ? '删除来源实例？' : 'Remove source instance?',
        message: isZh
            ? '将从来源列表中移除「${source.name}」，可随时在插件与仓库中重新添加。'
            : 'Remove "${source.name}" from your source list. You can re-add it anytime.',
        confirmLabel: isZh ? '删除' : 'Remove',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
      final deletingCurrent = widget.instanceId == source.id;
      await registry.store.remove(source.id);
      if (deletingCurrent && mounted) {
        _closePanel();
        router.go('/');
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  Widget _buildMainOrbVisual(
    BuildContext context,
    WowDesignTokens tokens,
    Color accentColor, {
    required bool isExpanded,
  }) {
    return Container(
      width: _orbSize,
      height: _orbSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: tokens.glassFill,
        border: Border.all(
          color: isExpanded
              ? accentColor
              : accentColor.withValues(alpha: 0.65),
          width: isExpanded ? 2.2 : 1.6,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isExpanded ? 0.34 : 0.24),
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
                color: tokens.surface,
                alignment: Alignment.center,
                child: Icon(
                  isExpanded ? Icons.close_rounded : Icons.layers_rounded,
                  size: 24,
                  color: accentColor,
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
        ? SourceBrandColors.resolve(Theme.of(context), brand).background
        : tokens.accent;

    // Anchor center when expanded so all radial satellites stay inside viewport.
    final expandedOrbCenterY = (dockedTop + _orbSize / 2).clamp(
      pad.top + 170.0,
      (size.height - pad.bottom - 180.0).clamp(pad.top + 170.0, size.height),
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
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closePanel,
                child: AnimatedContainer(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  color: Colors.black.withValues(alpha: 0.42),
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
                reducedMotion: reduced,
                accentColor: accentColor,
                onClose: _closePanel,
                onSelectHome: () {
                  final router = GoRouter.of(context);
                  _closePanel();
                  router.go('/');
                },
                onSelectSource: (source) {
                  final router = GoRouter.of(context);
                  _closePanel();
                  router.go(sourcePath(source.id));
                },
                onAddSource: () {
                  final router = GoRouter.of(context);
                  _closePanel();
                  unawaited(
                    _handleSwitchSelection(
                      context,
                      router,
                      registry,
                      _SourceSwitchAction.add,
                    ),
                  );
                },
                onLongPressSource: (ordered, index) {
                  if (registry == null) return;
                  unawaited(
                    _onSatelliteLongPress(context, registry, ordered, index),
                  );
                },
                hubChild: GestureDetector(
                  key: const Key('floating_source_orb_hub'),
                  onTap: _closePanel,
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
    this.onLongPress,
    this.sourceId,
    this.icon,
    this.selected = false,
  });

  final String keyId;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? sourceId;
  final IconData? icon;
  final bool selected;
}

class _RadialSourceOrbitLayer extends StatefulWidget {
  const _RadialSourceOrbitLayer({
    required this.registry,
    required this.currentInstance,
    required this.dockRight,
    required this.hubCenter,
    required this.reducedMotion,
    required this.accentColor,
    required this.onClose,
    required this.onSelectHome,
    required this.onSelectSource,
    required this.onAddSource,
    required this.onLongPressSource,
    required this.hubChild,
  });

  final SourceRegistry? registry;
  final String? currentInstance;
  final bool dockRight;
  final Offset hubCenter;
  final bool reducedMotion;
  final Color accentColor;
  final VoidCallback onClose;
  final VoidCallback onSelectHome;
  final ValueChanged<SourceInstance> onSelectSource;
  final VoidCallback onAddSource;
  final void Function(List<SourceInstance> ordered, int index) onLongPressSource;
  final Widget hubChild;

  @override
  State<_RadialSourceOrbitLayer> createState() =>
      _RadialSourceOrbitLayerState();
}

class _RadialSourceOrbitLayerState extends State<_RadialSourceOrbitLayer> {
  static const double _satSize = 48.0;
  static const double _slotWidth = 74.0;
  static const double _slotHeight = 68.0;
  static const int _innerCapacity = 5;
  static const int _outerCapacity = 7;
  static const int _maxPerPage = _innerCapacity + _outerCapacity;

  int _page = 0;

  List<Offset> _computePositions(int count, Size screen, EdgeInsets pad) {
    if (count == 0) return const [];
    final positions = <Offset>[];
    final innerCount = math.min(count, _innerCapacity);
    final outerCount = count - innerCount;

    void placeArc(int ringCount, double radius, double startDeg, double endDeg) {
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
          pad.top + _slotHeight / 2 + 8.0,
          screen.height - pad.bottom - _slotHeight / 2 - 12.0,
        );
        positions.add(Offset(clampedX, clampedY));
      }
    }

    if (widget.dockRight) {
      placeArc(innerCount, 98.0, 108.0, 252.0);
      if (outerCount > 0) {
        placeArc(outerCount, 174.0, 99.0, 261.0);
      }
    } else {
      placeArc(innerCount, 98.0, -72.0, 72.0);
      if (outerCount > 0) {
        placeArc(outerCount, 174.0, -81.0, 81.0);
      }
    }
    return positions;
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
        final ordered = widget.registry == null
            ? const <SourceInstance>[]
            : widget.registry!.store.switcherOrder(
                widget.registry!.store.instances
                    .where(
                      (s) =>
                          s.role == SourcePluginRole.content &&
                          s.enabled &&
                          widget.registry!.packages.isEnabled(s.pluginId),
                    )
                    .toList(),
              );

        final allItems = <_RadialOrbitItem>[
          if (widget.currentInstance != null)
            _RadialOrbitItem(
              keyId: 'home',
              label: isZh ? '首页' : 'Home',
              icon: Icons.home_rounded,
              onTap: widget.onSelectHome,
            ),
          for (var i = 0; i < ordered.length; i++)
            _RadialOrbitItem(
              keyId: 'src:${ordered[i].id}',
              label: ordered[i].name,
              sourceId: ordered[i].id,
              selected: ordered[i].id == widget.currentInstance,
              onTap: () => widget.onSelectSource(ordered[i]),
              onLongPress: () => widget.onLongPressSource(ordered, i),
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
                HapticFeedback.selectionClick();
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

        return TweenAnimationBuilder<double>(
          key: ValueKey('radial-page-$_page'),
          tween: Tween(begin: 0.0, end: 1.0),
          duration: widget.reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutBack,
          builder: (context, t, _) {
            final safeT = t.clamp(0.0, 1.0);
            return Stack(
              children: [
                for (var i = 0; i < visibleItems.length; i++)
                  Positioned(
                    left:
                        (widget.hubCenter.dx +
                            (positions[i].dx - widget.hubCenter.dx) * t) -
                        _slotWidth / 2,
                    top:
                        (widget.hubCenter.dy +
                            (positions[i].dy - widget.hubCenter.dy) * t) -
                        _slotHeight / 2,
                    width: _slotWidth,
                    height: _slotHeight,
                    child: Opacity(
                      opacity: safeT,
                      child: Transform.scale(
                        scale: 0.55 + 0.45 * safeT,
                        child: _RadialSatelliteButton(
                          item: visibleItems[i],
                          size: _satSize,
                          tokens: tokens,
                          accentColor: widget.accentColor,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: widget.hubCenter.dx - 25.0,
                  top: widget.hubCenter.dy - 25.0,
                  width: 50.0,
                  height: 50.0,
                  child: widget.hubChild,
                ),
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
  });

  final _RadialOrbitItem item;
  final double size;
  final WowDesignTokens tokens;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey('radial-orb:${item.keyId}'),
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      onLongPress: item.onLongPress,
      child: Stack(
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tokens.surface,
              border: Border.all(
                color: item.selected
                    ? accentColor
                    : Colors.white.withValues(alpha: 0.28),
                width: item.selected ? 2.4 : 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.34),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipOval(
              child: item.sourceId != null
                  ? SourceIdentityIcon(
                      item.sourceId!,
                      size: size,
                      circular: true,
                    )
                  : Center(
                      child: Icon(
                        item.icon ?? Icons.extension_outlined,
                        size: 22,
                        color: accentColor,
                      ),
                    ),
            ),
          ),
          // Perimeter-hugging name pill tucked along the lower rim of the circle
          Positioned(
            top: size - 9,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 72),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xCC121418),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: item.selected
                        ? accentColor.withValues(alpha: 0.75)
                        : Colors.white.withValues(alpha: 0.16),
                    width: 0.7,
                  ),
                ),
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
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
