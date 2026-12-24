import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/localization.dart';
import '../../plugins/plugin_packages.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_instance_directory.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

enum _SourceSwitchAction { home, add }

Future<void> showSourceSwitcher(
  BuildContext context,
  SourceRegistry? registry, {
  String? currentInstance,
}) async {
  HostStrings.bind(context);
  final router = GoRouter.of(context);
  final selection = await showWowActionSheet<Object>(
    context: context,
    builder: (sheetContext) => SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * .72,
      child: ListenableBuilder(
        listenable: Listenable.merge([if (registry != null) registry.store]),
        builder: (context, _) {
          final tokens = WowDesignTokens.of(context);
          final theme = Theme.of(context);
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WowDesignTokens.space20,
                  WowDesignTokens.space4,
                  WowDesignTokens.space12,
                  WowDesignTokens.space8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        ht('hSwitchSource379'),
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: ht('hPluginsAndRepositories103'),
                      icon: const Icon(Icons.extension_outlined),
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        router.push('/plugins');
                      },
                    ),
                  ],
                ),
              ),
              if (currentInstance != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WowDesignTokens.space16,
                    0,
                    WowDesignTokens.space16,
                    WowDesignTokens.space8,
                  ),
                  child: Material(
                    color: tokens.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        WowDesignTokens.cardRadius,
                      ),
                      side: BorderSide(
                        color: tokens.border.withValues(alpha: 0.5),
                        width: 0.5,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: const Icon(Icons.home_outlined),
                      title: Text(ht('hReturnHome196')),
                      subtitle: Text(ht('hMixedImages255')),
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: tokens.muted,
                        size: 20,
                      ),
                      onTap: () =>
                          Navigator.pop(sheetContext, _SourceSwitchAction.home),
                    ),
                  ),
                ),
              Expanded(
                child: registry == null
                    ? const SizedBox.shrink()
                    : StreamBuilder<int>(
                        stream: registry.packages.activationChanges,
                        builder: (_, _) => _ContentSourceInstances(
                          registry,
                          currentInstance,
                          select: (source) =>
                              Navigator.pop(sheetContext, source.id),
                          settings: (source) {
                            Navigator.pop(sheetContext);
                            router.go('${sourcePath(source.id)}/settings');
                          },
                          footer: _UnconfiguredSources(
                            registry: registry,
                            onSelected: (package) =>
                                Navigator.pop(sheetContext, package),
                          ),
                        ),
                      ),
              ),
              if (registry != null)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WowDesignTokens.space16,
                      WowDesignTokens.space8,
                      WowDesignTokens.space16,
                      WowDesignTokens.space12,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.add),
                        label: Text(ht('hAddSourceInstance484')),
                        onPressed: () => Navigator.pop(
                          sheetContext,
                          _SourceSwitchAction.add,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
  if (!context.mounted || selection == null) return;
  if (selection == _SourceSwitchAction.home) {
    router.go('/');
  } else if (selection is String) {
    router.go(sourcePath(selection));
  } else if (selection is SourcePackage && registry != null) {
    await _addSourceInstance(context, registry, selected: selection);
  } else if (selection == _SourceSwitchAction.add && registry != null) {
    await _addSourceInstance(context, registry);
  }
}

class _ContentSourceInstances extends StatefulWidget {
  const _ContentSourceInstances(
    this.registry,
    this.current, {
    required this.select,
    required this.settings,
    required this.footer,
  });
  final SourceRegistry registry;
  final String? current;
  final ValueChanged<SourceInstance> select, settings;
  final Widget footer;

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
          // The sheet gives this slot a tight height. Keep the indicator thin
          // while the directory is being checked and the sheet is entering.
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
        return ReorderableListView.builder(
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
                padding: const EdgeInsets.symmetric(
                  horizontal: WowDesignTokens.space16,
                  vertical: 3,
                ),
                child: Material(
                  color: isCurrent
                      ? Color.alphaBlend(
                          tokens.accent.withValues(alpha: 0.10),
                          tokens.surface,
                        )
                      : tokens.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      WowDesignTokens.cardRadius,
                    ),
                    side: BorderSide(
                      color: isCurrent
                          ? tokens.accent.withValues(alpha: 0.45)
                          : tokens.border.withValues(alpha: 0.5),
                      width: isCurrent ? 1.0 : 0.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: SourceIdentityIcon(source.id),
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
                          const SizedBox(width: WowDesignTokens.space8),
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
                          )
                        : null,
                    enabled: available,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: ht('hSourceSettings310'),
                          icon: const Icon(Icons.tune),
                          onPressed: () => widget.settings(source),
                        ),
                        const ExcludeSemantics(
                          child: Icon(Icons.drag_handle, size: 20),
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
  });
  final SourceRegistry registry;
  final ValueChanged<SourcePackage> onSelected;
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
      // Configured plugins have already been checked for their instance rows.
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
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WowDesignTokens.space16,
            vertical: WowDesignTokens.space8,
          ),
          child: Column(
            children: [
              for (final package in state.data ?? <SourcePackage>[])
                if (registry.packages.isEnabled(package.manifest.id))
                  WowSurfaceCard(
                    margin: const EdgeInsets.only(
                      bottom: WowDesignTokens.space8,
                    ),
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: SourceIdentityIcon.branding(
                        package.manifest.branding,
                      ),
                      title: Text(
                        package.manifest.nameFor(
                          uiLocaleCode(HostStrings.locale),
                        ),
                      ),
                      subtitle: Text(ht('hAddSourceInstance484')),
                      trailing: const Icon(Icons.add_rounded, size: 20),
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

/// The same anchor is used above the tab viewport and on pushed content pages.
class SourceSwitchOverlay extends StatelessWidget {
  const SourceSwitchOverlay({required this.child, this.instanceId, super.key});

  final Widget child;
  final String? instanceId;
  static const inset = 16.0;
  static const top = 4.0;
  static const height = 48.0;
  static double widthFor(String? id) => id == null ? height : 96.0;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      Positioned(
        top: MediaQuery.paddingOf(context).top + top,
        left: MediaQuery.paddingOf(context).left + inset,
        height: height,
        width: widthFor(instanceId),
        child: Material(
          color: Colors.transparent,
          child: instanceId == null
              ? const HostSourceSwitchButton()
              : SourceTitle(instanceId!),
        ),
      ),
    ],
  );
}
