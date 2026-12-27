import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/source_capability_policy.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_toast.dart';
import 'settings_template.dart';
import 'source_widgets.dart';

/// Per-instance capability toggles and one-tap Read-Only Mode settings page.
/// Reads the unmasked raw declaration ([SourceRegistry.rawSpecification]) so
/// capabilities disabled by the user remain visible and re-enableable.
class SourceCapabilitySettings extends StatefulWidget {
  const SourceCapabilitySettings(this.registry, this.instanceId, {super.key});

  final SourceRegistry registry;
  final String instanceId;

  @override
  State<SourceCapabilitySettings> createState() =>
      _SourceCapabilitySettingsState();
}

class _SourceCapabilitySettingsState extends State<SourceCapabilitySettings> {
  SourceDescription? _raw;
  Object? _error;
  bool _loading = true;
  final Set<CapabilityDomain> _expandedDomains = {};

  @override
  void initState() {
    super.initState();
    _raw = widget.registry.cachedRawDescription(widget.instanceId);
    if (_raw != null) _loading = false;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_raw == null && mounted) setState(() => _loading = true);
    try {
      SourceDescription desc;
      try {
        desc = await widget.registry.rawSpecification(widget.instanceId);
      } catch (_) {
        desc = await widget.registry.rawLocalSpecification(widget.instanceId);
      }
      if (!mounted) return;
      setState(() {
        _raw = desc;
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

  Future<void> _runUpdate(Future<void> Function() action) async {
    try {
      HapticFeedback.selectionClick();
      await action();
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);

    if (_loading && _raw == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _raw == null) {
      return SourceFailure(_error!, retry: _load);
    }
    final raw = _raw!;

    return ListenableBuilder(
      listenable: widget.registry.capabilityPolicies,
      builder: (context, _) {
        final policy = widget.registry.capabilityPolicies.policyFor(
          widget.instanceId,
        );
        final domains = SourceCapabilityProjector.inspectDomains(raw, policy);
        final rawEntries = raw.capabilities.entries;

        return SettingsPageBody(
          children: [
            // Hero Read-Only Mode Card
            WowSurfaceCard(
              margin: const EdgeInsets.only(bottom: WowDesignTokens.space12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  settingsSwitchTile(
                    key: const ValueKey('capability-readonly-switch'),
                    contentPadding: EdgeInsets.zero,
                    secondary: Icon(
                      policy.readOnly
                          ? Icons.lock_outline_rounded
                          : Icons.lock_open_rounded,
                      color: policy.readOnly ? tokens.accent : tokens.muted,
                    ),
                    title: Row(
                      children: [
                        Text(
                          isZh ? '只读模式' : 'Read-Only Mode',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (policy.readOnly) ...[
                          const SizedBox(width: 8),
                          WowStatusBadge(
                            label: isZh ? '保护中' : 'Active',
                            color: tokens.accent,
                          ),
                        ],
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        isZh
                            ? '一键隐藏收藏、关注、点赞、评论发送等写入口，并在运行时拦截所有非 GET/HEAD 写请求与上传；仍保留只读浏览与匿名作者映射。'
                            : 'Hides all remote write controls and blocks non-GET/HEAD requests and uploads at runtime while keeping read-only browsing and creator mapping.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ),
                    value: policy.readOnly,
                    onChanged: (value) => _runUpdate(
                      () => widget.registry.capabilityPolicies.setReadOnly(
                        widget.instanceId,
                        value,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Semantic Capability Domain Switches
            SettingsGroup(
              isZh ? '实例能力开关' : 'Instance Capabilities',
              footer: isZh
                  ? '仅对当前来源实例生效；关闭能力后，前端对应按钮、分区与底层操作将同步停止渲染与响应。'
                  : 'Scoped to this source instance only. Disabling a capability hides its UI and blocks execution.',
              children: [
                for (final item in domains)
                  _buildDomainTile(context, item, policy, isZh),
              ],
            ),

            // Individual Browse Entry Switches
            if (rawEntries.length > 1)
              SettingsGroup(
                isZh ? '插件浏览分区开关' : 'Browse Entries',
                footer: isZh
                    ? '关闭不需要的分区后，来源浏览页与插件内部底栏会同步隐藏该分区。'
                    : 'Disabled entries are removed from feeds and the source bottom bar.',
                children: [
                  for (final entry in rawEntries)
                    if (entry['id'] is String)
                      settingsSwitchTile(
                        key: ValueKey('capability-entry:${entry['id']}'),
                        title: Text('${entry['label'] ?? entry['id']}'),
                        subtitle: Text(
                          '${entry['id']}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                        value: !policy
                            .resolveBlockedEntries(raw)
                            .contains(entry['id']),
                        onChanged:
                            policy.isDomainDisabled(CapabilityDomain.browseFeed)
                            ? null
                            : (enabled) => _runUpdate(
                                () => widget.registry.capabilityPolicies
                                    .setEntryEnabled(
                                      widget.instanceId,
                                      entry['id'] as String,
                                      enabled,
                                    ),
                              ),
                      ),
                ],
              ),

            if (!policy.isDefault)
              Padding(
                padding: const EdgeInsets.only(top: WowDesignTokens.space8),
                child: OutlinedButton.icon(
                  key: const ValueKey('capability-reset-defaults'),
                  onPressed: () => _runUpdate(
                    () => widget.registry.capabilityPolicies.reset(
                      widget.instanceId,
                    ),
                  ),
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: Text(isZh ? '恢复默认能力' : 'Reset Capabilities'),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildDomainTile(
    BuildContext context,
    CapabilityDomainInspection item,
    SourceCapabilityPolicy policy,
    bool isZh,
  ) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final expanded = _expandedDomains.contains(item.domain);
    final hasOps = item.operations.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        settingsSwitchTile(
          key: ValueKey('capability-domain:${item.domain.id}'),
          title: Row(
            children: [
              Expanded(child: Text(item.domain.label(isZh))),
              if (item.lockedByReadOnly)
                WowStatusBadge(
                  label: isZh ? '只读锁定' : 'Read-only',
                  color: tokens.muted,
                ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.domain.description(isZh),
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
              if (hasOps)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setState(() {
                      if (expanded) {
                        _expandedDomains.remove(item.domain);
                      } else {
                        _expandedDomains.add(item.domain);
                      }
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isZh
                                ? '${item.operations.length} 项底层操作'
                                : '${item.operations.length} operations',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Icon(
                            expanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 16,
                            color: tokens.accent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          value: item.enabled,
          onChanged: item.lockedByReadOnly
              ? null
              : (enabled) => _runUpdate(
                  () => widget.registry.capabilityPolicies.setDomainEnabled(
                    widget.instanceId,
                    item.domain,
                    enabled,
                  ),
                ),
        ),
        if (expanded && hasOps)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final op in item.operations)
                  FilterChip(
                    key: ValueKey('capability-op:$op'),
                    visualDensity: VisualDensity.compact,
                    label: Text(op, style: theme.textTheme.labelSmall),
                    selected:
                        item.enabled && !policy.disabledOperations.contains(op),
                    onSelected: !item.enabled
                        ? null
                        : (selected) => _runUpdate(
                            () => widget.registry.capabilityPolicies
                                .setOperationEnabled(
                                  widget.instanceId,
                                  op,
                                  selected,
                                ),
                          ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
