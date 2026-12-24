import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:flutter/material.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/global_search_controller.dart';
import '../../plugins/saved_search.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_components.dart';
import 'gallery_controls.dart';
import 'settings_template.dart';
import 'source_identity_icon.dart';

/// Edits local values only. No registry or request callback is available here.
class SavedSearchEditor extends StatefulWidget {
  const SavedSearchEditor({
    required this.scheme,
    required this.providers,
    super.key,
  });
  final SavedSearch scheme;
  final List<SourceSearchProvider> providers;
  @override
  State<SavedSearchEditor> createState() => _SavedSearchEditorState();
}

class _SavedSearchEditorState extends State<SavedSearchEditor> {
  late final _name = TextEditingController(text: widget.scheme.name);
  late final _query = TextEditingController(text: widget.scheme.query);
  late String _object = widget.scheme.object;
  late final _selected = widget.scheme.sources.map((s) => s.instanceId).toSet();
  late final _conditions = {
    for (final s in widget.scheme.sources)
      s.instanceId: Map<String, dynamic>.from(s.conditions),
  };
  late final _queries = {
    for (final p in widget.providers)
      p.instance.id: TextEditingController(
        text:
            widget.scheme.sources
                .where((s) => s.instanceId == p.instance.id)
                .firstOrNull
                ?.queryOverride ??
            '',
      ),
  };
  String? _error;

  SourceSearchProvider? _provider(String id) =>
      widget.providers.where((p) => p.instance.id == id).firstOrNull;
  SavedSearchSource _source(String id) => SavedSearchSource(
    instanceId: id,
    queryOverride: _queries[id]?.text.trim().isNotEmpty == true
        ? _queries[id]!.text.trim()
        : widget.scheme.sources
              .where((s) => s.instanceId == id && _queries[id] == null)
              .firstOrNull
              ?.queryOverride,
    conditions: _conditions[id] ?? const {},
  );

  void _save() {
    if (_name.text.trim().isEmpty ||
        _selected.isEmpty ||
        _query.text.trim().isEmpty &&
            !_selected.any(
              (id) => _source(id).queryOverride?.isNotEmpty == true,
            )) {
      setState(() => _error = ht('hSavedSearchRequired'));
      return;
    }
    Navigator.pop(
      context,
      SavedSearch(
        id: widget.scheme.id,
        name: _name.text.trim(),
        query: _query.text.trim(),
        object: _object,
        sources: _selected.map(_source).toList(),
      ),
    );
  }

  Widget _sourceFields(String id) {
    final provider = _provider(id);
    if (provider == null) {
      return WowSettingsCard(
        child: ListTile(
          title: Text(id),
          subtitle: Text(ht('hSavedSearchUnavailable')),
          trailing: IconButton(
            tooltip: ht('hSavedSearchRemoveSource'),
            icon: const HostActionIcon(null, Icons.remove_circle_outline),
            onPressed: () => setState(() => _selected.remove(id)),
          ),
        ),
      );
    }
    final config = _source(id);
    final entry = provider.description.searchEntry(
      _object,
      config.conditions['entry'],
    );
    final controls = provider.description.capabilities.controls(
      'search',
      entry,
    );
    final fixed =
        provider.description.search.target(_object)?.parameters ??
        const <String, dynamic>{};
    final values = {
      ...controls.normalize({...config.conditions, ...fixed}),
      ...config.conditions,
      ...fixed,
    };
    final scoped = controls.forValues(values);
    final fixedKeys =
        provider.description.search.target(_object)?.parameters.keys.toSet() ??
        <String>{};
    return WowSettingsCard(
      child: ExpansionTile(
        key: ValueKey('scheme-source:$id'),
        initiallyExpanded: true,
        leading: SourceIdentityIcon(id),
        title: Text(provider.instance.name),
        childrenPadding: const EdgeInsets.fromLTRB(
          WowDesignTokens.space8,
          0,
          WowDesignTokens.space8,
          WowDesignTokens.space12,
        ),
        children: [
          if (!config.supports(provider.description, _object))
            SettingsStatusBanner(
              tone: SettingsBannerTone.warning,
              title: ht('hSavedSearchNeedsAdjustment'),
              message: config.conditions.toString(),
              actionLabel: ht('hSavedSearchResetSource'),
              onAction: () => setState(
                () => _conditions[id] = SavedSearchSource.editable(
                  provider.description,
                  _object,
                  const {},
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(WowDesignTokens.space8),
            child: TextField(
              key: ValueKey('scheme-query:$id'),
              controller: _queries[id],
              decoration: InputDecoration(
                labelText: ht('hSavedSearchOverride'),
                hintText: ht('hSavedSearchUseCommon'),
              ),
            ),
          ),
          GalleryFields(
            fields: scoped.filters,
            values: values,
            hiddenKeys: {...SavedSearchSource.reserved, ...fixedKeys},
            onChanged: (key, value) => setState(() {
              // Preserve invalid old values until deliberately changed or reset.
              _conditions[id] = {...config.conditions, key: value};
            }),
          ),
          if (scoped.sorts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(WowDesignTokens.space8),
              child: DropdownButtonFormField<String>(
                key: ValueKey('scheme-sort:$id:${values['sort']}'),
                initialValue:
                    scoped.sorts.any(
                      (s) =>
                          s['value'] == values['sort'] ||
                          s['reverse'] != null &&
                              s['reverse'] == values['sort'],
                    )
                    ? values['sort'] as String?
                    : null,
                decoration: InputDecoration(labelText: ht('hSavedSearchSort')),
                isExpanded: true,
                items: [
                  for (final sort in scoped.sorts) ...[
                    DropdownMenuItem(
                      value: '${sort['value']}',
                      child: Text('${sort['label']}'),
                    ),
                    if (sort['reverse'] != null)
                      DropdownMenuItem(
                        value: '${sort['reverse']}',
                        child: Text(
                          '${sort['label']} · ${ht('hSavedSearchReverse')}',
                        ),
                      ),
                  ],
                ],
                onChanged: (value) => setState(
                  () => _conditions[id] = {...config.conditions, 'sort': value},
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(ht('hSavedSearchEdit')),
      actions: [
        IconButton(
          tooltip: ht('hSave44'),
          onPressed: _save,
          icon: const HostActionIcon(null, Icons.save_outlined),
        ),
      ],
    ),
    body: SettingsPageBody(
      children: [
        if (_error != null)
          SettingsStatusBanner(
            tone: SettingsBannerTone.danger,
            message: _error!,
          ),
        SettingsGroup(
          ht('hSavedSearchEdit'),
          footer: ht('hSavedSearchEditHint'),
          children: [
            Padding(
              padding: const EdgeInsets.all(WowDesignTokens.space16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('scheme-name'),
                    controller: _name,
                    decoration: InputDecoration(labelText: ht('hName347')),
                  ),
                  const SizedBox(height: WowDesignTokens.space12),
                  TextField(
                    key: const ValueKey('scheme-query'),
                    controller: _query,
                    decoration: InputDecoration(
                      labelText: ht('hSavedSearchCommon'),
                    ),
                  ),
                  const SizedBox(height: WowDesignTokens.space12),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                        value: 'works',
                        label: Text(ht('hWork686')),
                      ),
                      ButtonSegment(
                        value: 'creators',
                        label: Text(ht('hCreator695')),
                      ),
                    ],
                    selected: {_object},
                    onSelectionChanged: (v) =>
                        setState(() => _object = v.single),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsGroup(
          ht('hGlobalSearch405'),
          children: [
            for (final provider in widget.providers)
              CheckboxListTile(
                secondary: SourceIdentityIcon(provider.instance.id),
                value: _selected.contains(provider.instance.id),
                title: Text(provider.instance.name),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _selected.add(provider.instance.id);
                    _conditions.putIfAbsent(
                      provider.instance.id,
                      () => SavedSearchSource.editable(
                        provider.description,
                        _object,
                        const {},
                      ),
                    );
                  } else {
                    _selected.remove(provider.instance.id);
                  }
                }),
              ),
          ],
        ),
        for (final id in _selected) _sourceFields(id),
      ],
    ),
  );
  @override
  void dispose() {
    _name.dispose();
    _query.dispose();
    for (final controller in _queries.values) {
      controller.dispose();
    }
    super.dispose();
  }
}
