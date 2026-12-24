import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import 'search_coverage.dart';
import 'settings_template.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';

class SearchHelpButton extends StatelessWidget {
  const SearchHelpButton({required this.rows, this.changes, super.key});
  final List<SearchCoverage> Function() rows;
  final Listenable? changes;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: ht('hSearchHelpTitle'),
    icon: const Icon(Icons.help_outline),
    onPressed: () {
      // Returning from help must not refocus the query and start suggestions.
      FocusManager.instance.primaryFocus?.unfocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SearchHelpPage(rows: rows, changes: changes),
        ),
      );
    },
  );
}

/// Uses only declarations and existing session state; never initiates requests.
class SearchHelpPage extends StatelessWidget {
  const SearchHelpPage({required this.rows, this.changes, super.key});
  final List<SearchCoverage> Function() rows;
  final Listenable? changes;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    Widget content() => ListView(
      padding: wowScrollPadding(context, const EdgeInsets.all(16)),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            ht('hSearchHelpBoundary'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: WowDesignTokens.of(context).muted,
            ),
          ),
        ),
        for (final row in rows()) _source(context, row),
      ],
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: wowSystemOverlayStyle(context),
      child: Scaffold(
        appBar: AppBar(title: Text(ht('hSearchHelpTitle'))),
        body: changes == null
            ? content()
            : ListenableBuilder(
                listenable: changes!,
                builder: (_, _) => content(),
              ),
      ),
    );
  }

  Widget _sourceIcon(BuildContext context, String instanceId) {
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
            null ||
        context.findAncestorWidgetOfExactType<ProviderScope>() != null;
    if (hasScope) return SourceIdentityIcon(instanceId);
    return Icon(
      Icons.extension_outlined,
      size: 20,
      color: WowDesignTokens.of(context).muted,
    );
  }

  Widget _source(BuildContext context, SearchCoverage row) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    if (row.discoveryError != null) {
      return WowSurfaceCard(
        margin: const EdgeInsets.only(bottom: WowDesignTokens.space12),
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: _sourceIcon(context, row.provider.instance.id),
          title: Text(row.provider.instance.name),
          subtitle: Text(
            '${ht(row.reason)}\n${sourceError(row.discoveryError!)}',
          ),
        ),
      );
    }
    final d = row.provider.description, s = row.provider.description.search;
    final controls = d.capabilities.controls(
      'search',
      row.group?.entry ?? s.target(row.object)?.entry ?? s.defaultEntry,
    );
    final effective = {
      ...controls.normalize(row.group?.parameters('') ?? controls.defaults),
      ...?s.target(row.object)?.parameters,
    };
    final error = row.discoveryError ?? row.group?.error;
    final visibleFields = [
      ..._visibleFields(controls.filters, effective),
      ...controls.sorts.where(
        (field) => BrowseControls.visible(field, effective),
      ),
    ];
    final hints = [
      for (final hint in d.searchHints)
        if (hint['label'] is String && hint['suffix'] is String) hint,
    ];
    return WowSurfaceCard(
      margin: const EdgeInsets.only(bottom: WowDesignTokens.space12),
      padding: const EdgeInsets.all(WowDesignTokens.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _sourceIcon(context, row.provider.instance.id),
              const SizedBox(width: WowDesignTokens.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.provider.instance.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: WowDesignTokens.space2),
                    Text(
                      ht(row.reason),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: WowDesignTokens.space12),
            SettingsStatusBanner(
              tone: SettingsBannerTone.danger,
              margin: EdgeInsets.zero,
              message: sourceError(error),
            ),
          ],
          if (s.scope.trim().isNotEmpty) ...[
            const SizedBox(height: WowDesignTokens.space12),
            Text(s.scope, style: theme.textTheme.bodyMedium),
          ],
          const SizedBox(height: WowDesignTokens.space12),
          Wrap(
            spacing: WowDesignTokens.space8,
            runSpacing: WowDesignTokens.space4,
            children: [
              for (final target in s.targets)
                WowStatusBadge(label: target.label, color: tokens.accent),
              if (d.auth.kind != 'none')
                WowStatusBadge(
                  label:
                      '${ht('hSearchHelpAuth')}: ${d.auth.data['label'] ?? d.auth.kind}',
                  color: tokens.muted,
                ),
            ],
          ),
          const SizedBox(height: WowDesignTokens.space8),
          Text(
            '${ht('hSearchHelpObjects')}: ${s.targets.map((t) => t.label).join(', ')}',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          if (s.requiredConfig.isNotEmpty) ...[
            const SizedBox(height: WowDesignTokens.space4),
            Text(
              '${ht('hSearchHelpConfig')}: ${s.requiredConfig.join(', ')}',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
          ],
          const SizedBox(height: WowDesignTokens.space4),
          Text(
            ht('hSearchHelpAuthUnknown'),
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          if (s.inputs.isNotEmpty) ...[
            const SizedBox(height: WowDesignTokens.space8),
            Wrap(
              spacing: WowDesignTokens.space8,
              runSpacing: WowDesignTokens.space4,
              children: [
                for (final input in s.inputs)
                  WowStatusBadge(
                    label:
                        '${ht(input['type'] == 'creator' ? 'hSearchHelpCreatorDirect' : 'hSearchHelpWorkDirect')}: ${ht(switch (input['kind']) {
                          'numeric' => 'hSearchHelpNumeric',
                          'handle' => 'hSearchHelpHandle',
                          _ => 'hSearchHelpUrl',
                        })}',
                    color: tokens.muted,
                  ),
              ],
            ),
          ],
          if (visibleFields.isNotEmpty) ...[
            const SizedBox(height: WowDesignTokens.space12),
            Wrap(
              spacing: WowDesignTokens.space8,
              runSpacing: WowDesignTokens.space4,
              children: [
                for (final field in visibleFields)
                  WowStatusBadge(
                    label:
                        '${field['label'] ?? field['key'] ?? field['value']} · ${ht(BrowseControls.loaded(field) ? 'hSearchHelpLoaded' : 'hSearchHelpRemote')}',
                    color: BrowseControls.loaded(field)
                        ? tokens.muted
                        : tokens.accent,
                  ),
              ],
            ),
          ],
          if (hints.isNotEmpty) ...[
            const SizedBox(height: WowDesignTokens.space12),
            Wrap(
              spacing: WowDesignTokens.space8,
              runSpacing: WowDesignTokens.space4,
              children: [
                for (final hint in hints)
                  WowStatusBadge(
                    label: '${hint['label']}: ${hint['suffix']}',
                    color: tokens.muted,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

Iterable<Map<String, dynamic>> _visibleFields(
  List<Map<String, dynamic>> fields,
  Map<String, dynamic> effective,
) sync* {
  for (final field in fields) {
    if (!BrowseControls.visible(field, effective)) continue;
    if (field['type'] == 'group') {
      yield* _visibleFields(jsonMaps(field['children']), effective);
    } else {
      yield field;
    }
  }
}
