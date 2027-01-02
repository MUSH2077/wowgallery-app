import 'dart:async';

import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/haptics.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_toast.dart';
import 'settings_template.dart';
import 'source_widgets.dart';
import 'surface/source_surface_host.dart';

/// Settings subpage for choosing a source instance's default home page:
/// plugin default, any declared `renderSurface` declarative page, browse tab,
/// or direct browse entry.
class SourceDefaultHomeSettings extends StatefulWidget {
  const SourceDefaultHomeSettings(this.registry, this.instanceId, {super.key});

  final SourceRegistry registry;
  final String instanceId;

  @override
  State<SourceDefaultHomeSettings> createState() =>
      _SourceDefaultHomeSettingsState();
}

class _SourceDefaultHomeSettingsState extends State<SourceDefaultHomeSettings> {
  SourceDescription? _raw;
  SourceDescription? _effective;
  Object? _error;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _raw = widget.registry.cachedRawDescription(widget.instanceId);
    _effective = widget.registry.cachedDescription(widget.instanceId);
    if (_raw != null && _effective != null) _loading = false;
    widget.registry.capabilityPolicies.addListener(_onPolicyChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.registry.capabilityPolicies.removeListener(_onPolicyChanged);
    super.dispose();
  }

  void _onPolicyChanged() {
    if (mounted) unawaited(_load());
  }

  Future<void> _load() async {
    if (_raw == null && mounted) setState(() => _loading = true);
    try {
      SourceDescription raw;
      SourceDescription effective;
      try {
        raw = await widget.registry.rawSpecification(widget.instanceId);
        effective = await widget.registry.specification(widget.instanceId);
      } catch (_) {
        raw = await widget.registry.rawLocalSpecification(widget.instanceId);
        effective = await widget.registry.localSpecification(widget.instanceId);
      }
      if (!mounted) return;
      setState(() {
        _raw = raw;
        _effective = effective;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _select(SourceStartHomeConfig next) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      WowHaptics.selectionClick();
      final current = widget.registry.store.find(widget.instanceId);
      final updatedConfig = next.applyToConfig(current.config);
      await widget.registry.store.save(current.copyWith(config: updatedConfig));
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _autoSummary(SourceDescription? effective, bool isZh) {
    if (effective == null) return ht('hSourceDefaultStartPageHint');
    final defaultId = effective.navigation.startDestination;
    final dest =
        effective.navigation.destinations
            .where((d) => d.kind == 'browse' && d.id == defaultId)
            .firstOrNull ??
        effective.navigation.destinations
            .where((d) => d.kind == 'browse')
            .firstOrNull;
    if (dest != null) {
      return isZh ? '当前默认：${dest.label}' : 'Current default: ${dest.label}';
    }
    return ht('hSourceDefaultStartPageHint');
  }

  Widget _optionTile({
    required Key key,
    required IconData icon,
    required String title,
    required String? subtitle,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
    Widget? badge,
  }) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
    return ListTile(
      key: key,
      enabled: enabled && !_saving,
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: WowDesignTokens.space12,
        vertical: WowDesignTokens.space4,
      ),
      leading: SettingsIcon(icon, sourceInstanceId: widget.instanceId),
      title: largeText && badge != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title),
                const SizedBox(height: WowDesignTokens.space4),
                badge,
              ],
            )
          : badge == null
          ? Text(title)
          : Row(
              children: [
                Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: WowDesignTokens.space8),
                badge,
              ],
            ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
      trailing: selected
          ? Icon(Icons.check_rounded, color: tokens.accent)
          : null,
      selected: selected,
      onTap: enabled && !_saving ? onTap : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';

    if (_loading && _raw == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _raw == null) {
      return SourceFailure(_error!, retry: _load);
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.registry.store,
        widget.registry.capabilityPolicies,
      ]),
      builder: (context, _) {
        final raw = _raw!;
        final effective = _effective ?? raw;
        final instance = widget.registry.store.find(widget.instanceId);
        final config = SourceStartHomeConfig.fromInstanceConfig(
          instance.config,
        );

        final rawSurfaces = resolveDeclaredSurfaces(raw);
        final effectiveSurfaceIds = resolveDeclaredSurfaces(
          effective,
        ).map((s) => s.surfaceId).toSet();

        final rawDestinations = raw.navigation.destinations
            .where((d) => d.kind == 'browse')
            .toList();
        final effectiveDestIds = effective.navigation.destinations
            .where((d) => d.kind == 'browse')
            .map((d) => d.id)
            .toSet();

        final surfaceEntryIds = rawSurfaces
            .map((s) => s.entryId)
            .whereType<String>()
            .toSet();
        final rawEntries = raw.capabilities.entries
            .where(
              (e) =>
                  e['enabled'] != false &&
                  e['id'] is String &&
                  !surfaceEntryIds.contains(e['id']),
            )
            .toList();
        final effectiveEntryIds = effective.capabilities.entries
            .where((e) => e['enabled'] != false && e['id'] is String)
            .map((e) => e['id'] as String)
            .toSet();

        return SettingsPageBody(
          children: [
            if (_saving) const LinearProgressIndicator(),
            SettingsGroup(
              isZh ? '自动' : 'Automatic',
              children: [
                _optionTile(
                  key: const ValueKey('default-home-option:auto'),
                  icon: Icons.auto_awesome_outlined,
                  title: ht('hSourceDefaultStartPageAuto'),
                  subtitle: _autoSummary(effective, isZh),
                  selected: config.isAuto,
                  enabled: true,
                  onTap: () => _select(const SourceStartHomeConfig()),
                ),
              ],
            ),
            SettingsGroup(
              isZh ? '声明式页面' : 'Declarative Pages',
              footer: rawSurfaces.isEmpty
                  ? null
                  : isZh
                  ? '由插件通过 renderSurface 声明，可作为进入此来源时的独立首页。'
                  : 'Declared by the plugin via renderSurface and rendered directly on entry.',
              children: rawSurfaces.isEmpty
                  ? [
                      Padding(
                        padding: const EdgeInsets.all(WowDesignTokens.space12),
                        child: SettingsStatusBanner(
                          margin: EdgeInsets.zero,
                          tone: SettingsBannerTone.info,
                          message: isZh
                              ? '此插件暂未声明 renderSurface 声明式页面。'
                              : 'This plugin does not declare any renderSurface declarative pages yet.',
                        ),
                      ),
                    ]
                  : [
                      for (final surface in rawSurfaces)
                        Builder(
                          builder: (_) {
                            final available = effectiveSurfaceIds.contains(
                              surface.surfaceId,
                            );
                            final selected =
                                config.surfaceId == surface.surfaceId;
                            final subtitle = available
                                ? surface.surfaceId
                                : isZh
                                ? '${surface.surfaceId} · 已被能力策略禁用'
                                : '${surface.surfaceId} · Disabled by capability policy';
                            return _optionTile(
                              key: ValueKey(
                                'default-home-option:surface:${surface.surfaceId}',
                              ),
                              icon: surface.icon,
                              title: surface.label,
                              subtitle: subtitle,
                              selected: selected,
                              enabled: available,
                              badge: WowStatusBadge(
                                label: isZh ? '声明式页面' : 'Declarative',
                              ),
                              onTap: () => _select(
                                SourceStartHomeConfig(
                                  surfaceId: surface.surfaceId,
                                  entryId: surface.entryId,
                                  destinationId: surface.destinationId,
                                ),
                              ),
                            );
                          },
                        ),
                    ],
            ),
            if (rawDestinations.isNotEmpty)
              SettingsGroup(
                isZh ? '浏览栏目' : 'Browse Tabs',
                children: [
                  for (final dest in rawDestinations)
                    Builder(
                      builder: (_) {
                        final available = effectiveDestIds.contains(dest.id);
                        final selected =
                            config.surfaceId == null &&
                            config.entryId == null &&
                            config.destinationId == dest.id;
                        final subtitle = available
                            ? null
                            : isZh
                            ? '已被能力策略禁用'
                            : 'Disabled by capability policy';
                        return _optionTile(
                          key: ValueKey('default-home-option:dest:${dest.id}'),
                          icon: sourceNavigationIcon(dest.icon),
                          title: dest.label,
                          subtitle: subtitle,
                          selected: selected,
                          enabled: available,
                          onTap: () => _select(
                            SourceStartHomeConfig(destinationId: dest.id),
                          ),
                        );
                      },
                    ),
                ],
              ),
            if (raw.capabilities.entries.length > 1 && rawEntries.isNotEmpty)
              SettingsGroup(
                isZh ? '直达入口' : 'Direct Entries',
                children: [
                  for (final entry in rawEntries)
                    Builder(
                      builder: (_) {
                        final entryId = entry['id'] as String;
                        final label = '${entry['label'] ?? entryId}';
                        final available = effectiveEntryIds.contains(entryId);
                        final selected =
                            config.surfaceId == null &&
                            config.entryId == entryId;
                        final owner = rawDestinations
                            .where((d) => d.entries.contains(entryId))
                            .firstOrNull;
                        final iconRaw = entry['icon'];
                        final subtitle = available
                            ? entryId
                            : isZh
                            ? '$entryId · 已被能力策略禁用'
                            : '$entryId · Disabled by capability policy';
                        return _optionTile(
                          key: ValueKey('default-home-option:entry:$entryId'),
                          icon: iconRaw is String && iconRaw.isNotEmpty
                              ? sourceNavigationIcon(iconRaw)
                              : Icons.dynamic_feed_outlined,
                          title: label,
                          subtitle: subtitle,
                          selected: selected,
                          enabled: available,
                          onTap: () => _select(
                            SourceStartHomeConfig(
                              entryId: entryId,
                              destinationId: owner?.id,
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}
