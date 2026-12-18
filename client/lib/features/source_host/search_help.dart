import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import 'search_coverage.dart';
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
        for (final row in rows()) _source(row),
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

  Widget _source(SearchCoverage row) {
    if (row.discoveryError != null) {
      return WowSurfaceCard(
        margin: const EdgeInsets.only(bottom: 10),
        padding: EdgeInsets.zero,
        child: ListTile(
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
    return WowSurfaceCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row.provider.instance.name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(ht(row.reason)),
          if (error != null) Text(sourceError(error)),
          Text(s.scope),
          Text(
            '${ht('hSearchHelpObjects')}: ${s.targets.map((t) => t.label).join(', ')}',
          ),
          if (s.requiredConfig.isNotEmpty)
            Text('${ht('hSearchHelpConfig')}: ${s.requiredConfig.join(', ')}'),
          Text(ht('hSearchHelpAuthUnknown')),
          if (d.auth.kind != 'none')
            Text(
              '${ht('hSearchHelpAuth')}: ${d.auth.data['label'] ?? d.auth.kind}',
            ),
          for (final input in s.inputs)
            Text(
              '${ht(input['type'] == 'creator' ? 'hSearchHelpCreatorDirect' : 'hSearchHelpWorkDirect')}: ${ht(switch (input['kind']) {
                'numeric' => 'hSearchHelpNumeric',
                'handle' => 'hSearchHelpHandle',
                _ => 'hSearchHelpUrl',
              })}',
            ),
          for (final field in [
            ..._visibleFields(controls.filters, effective),
            ...controls.sorts.where(
              (field) => BrowseControls.visible(field, effective),
            ),
          ])
            Text(
              '${field['label'] ?? field['key'] ?? field['value']} · ${ht(BrowseControls.loaded(field) ? 'hSearchHelpLoaded' : 'hSearchHelpRemote')}',
            ),
          for (final hint in d.searchHints)
            if (hint['label'] is String && hint['suffix'] is String)
              Text('${hint['label']}: ${hint['suffix']}'),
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
