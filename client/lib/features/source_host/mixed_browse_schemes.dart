import 'package:wowgallery/plugins/source_browse_policy.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/mixed_browse_scheme.dart';
import '../../plugins/mixed_creator_preferences.dart';
import '../../plugins/mixed_participation.dart';
import 'creator_library_actions.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/plugin_runtime.dart';
import '../../shared/widgets/host_action_theme.dart';
import 'mixed_creator_browser.dart';
import 'mixed_browse_scheme_editor.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

/// Sessions are keyed by scheme identity, never by display name or list index.
class MixedBrowseSchemes extends StatefulWidget {
  const MixedBrowseSchemes(this.registry, this.library, {super.key});
  final SourceRegistry registry;
  final CreatorLibraryStore library;
  @override
  State<MixedBrowseSchemes> createState() => _MixedBrowseSchemesState();
}

class _MixedBrowseSchemesState extends State<MixedBrowseSchemes> {
  final _sessions = <String, MixedBrowseScheme?>{};
  final _specifications = <String, SourceDescription>{};
  String _selected = '';
  bool _managing = false;
  int _runVersion = 0;
  PluginCancellation? _metadataCancellation;
  @override
  void initState() {
    super.initState();
    final saved = widget.library.settings['mixed/activeScheme'];
    final scheme = widget.library.mixedSchemes
        .where((s) => s.id == saved)
        .firstOrNull;
    _selected = scheme?.id ?? '';
    _sessions[_selected] = scheme;
    widget.library.addListener(_libraryChanged);
  }

  void _libraryChanged() {
    if (!mounted) return;
    final ids = widget.library.mixedSchemes.map((s) => s.id).toSet();
    setState(() {
      _sessions.removeWhere((id, _) => id.isNotEmpty && !ids.contains(id));
      if (_selected.isNotEmpty && !ids.contains(_selected)) {
        _selected = '';
        _sessions[''] = null;
      }
    });
  }

  Future<void> _run(String id) async {
    final version = ++_runVersion;
    try {
      if (id.isEmpty && widget.library.settings['mixed/defaultDraft'] is Map) {
        final draft = jsonMap(widget.library.settings['mixed/defaultDraft']);
        await widget.library.setSetting('mixed/all', {
          ...jsonMap(widget.library.settings['mixed/all']),
          for (final field in [
            'sort',
            'mediaRange',
            'excludedAuthors',
            'excludedAccounts',
            'memberStreams',
          ])
            if (draft.containsKey(field)) field: draft[field],
        });
        await widget.library.setSetting('mixed/defaultDraft', null);
      }
      await widget.library.setSetting('mixed/activeScheme', id);
      if (!mounted || version != _runVersion) return;
      final scheme = widget.library.mixedSchemes
          .where((s) => s.id == id)
          .firstOrNull;
      if (id.isNotEmpty && scheme == null) return;
      setState(() {
        _sessions[id] = scheme;
        _selected = id;
        // Only visited schemes get a session. Inactive sessions are paused,
        // but retain their accepted pages and reading position until deletion
        // or this host is disposed; switching never silently resets a cursor.
      });
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  Map<String, List<CreatorWorkStream>> _streams() => {
    for (final creator in widget.library.items)
      for (final account in creator.accounts)
        mixedMemberKey(creator.id, account.id): [
          ...?_specifications[account.instanceId]?.creatorStreams,
        ],
  };

  MixedBrowseScheme _capture(
    Map<String, List<CreatorWorkStream>> streams, {
    bool forDefault = false,
  }) {
    final active = forDefault ? null : _sessions[_selected];
    if (active != null) {
      return active.copy(id: creatorUuid(), name: ht('hMixedSchemeNew'));
    }
    final scope =
        forDefault && widget.library.settings['mixed/defaultDraft'] is Map
        ? 'mixed/defaultDraft'
        : 'mixed/all';
    final settings = jsonMap(widget.library.settings[scope]);
    final selection = MixedCreatorSelection(settings, all: true);
    return MixedBrowseScheme(
      id: creatorUuid(),
      name: ht(forDefault ? 'hMixedSchemeDefault' : 'hMixedSchemeNew'),
      sort: settings['sort'] as String? ?? 'newest',
      mediaRange: settings['mediaRange'] as String? ?? 'image',
      members: [
        for (final c in widget.library.items)
          if (selection.includesAuthor(c.id))
            for (final a in c.accounts)
              if (a.bound && selection.includesAccount(a.id))
                MixedBrowseMember(
                  creatorId: c.id,
                  accountId: a.id,
                  instanceId: a.instanceId,
                  remoteId: a.creatorId,
                  name: '${c.name} · ${a.name}',
                  streams: (streams[mixedMemberKey(c.id, a.id)] ?? []).isEmpty
                      ? List<String>.from(
                          _defaultMember(settings, c.id, a)?['streams']
                                  as List? ??
                              [],
                        )
                      : [
                          for (final s
                              in streams[mixedMemberKey(c.id, a.id)] ??
                                  <CreatorWorkStream>[])
                            if (widget.library.mixedPreferences.entryEnabled(
                                  a.instanceId,
                                  s,
                                  creatorId: c.id,
                                ) &&
                                _defaultStreamSelected(settings, c.id, a, s.id))
                              s.id,
                        ],
                ),
      ],
    );
  }

  bool _defaultStreamSelected(
    Map<String, dynamic> settings,
    String creator,
    CreatorAccount account,
    String stream,
  ) {
    final saved = _defaultMember(settings, creator, account);
    return saved == null || (saved['streams'] as List? ?? []).contains(stream);
  }

  Map<String, dynamic>? _defaultMember(
    Map<String, dynamic> settings,
    String creator,
    CreatorAccount account,
  ) => jsonMaps(settings['memberStreams'])
      .where(
        (m) =>
            m['creatorId'] == creator &&
            m['accountId'] == account.id &&
            m['instanceId'] == account.instanceId &&
            m['remoteId'] == account.creatorId,
      )
      .firstOrNull;

  Future<void> _manage() async {
    setState(() => _managing = true);
    final cancellation = _metadataCancellation = PluginCancellation();
    final errors = <String, Object>{};
    late final MixedParticipationCatalog catalog;
    try {
      catalog = await MixedParticipationCatalog.load(
        widget.registry,
        cancellation: cancellation,
      );
    } catch (error) {
      if (!mounted || cancellation.isCancelled) return;
      setState(() => _managing = false);
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
      return;
    }
    if (!mounted || cancellation.isCancelled) return;
    _specifications.clear();
    for (final entry in catalog.instances.entries) {
      if (entry.value case final description?) {
        _specifications[entry.key] = description;
      } else {
        errors[entry.key] = StateError(ht('hMixedPendingConfirmation'));
      }
    }
    final streams = _streams();
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _MixedSchemeLibrary(
          library: widget.library,
          draft: _capture(streams),
          defaultDraft: () => _capture(streams, forDefault: true),
          streams: streams,
          errors: errors,
          catalog: catalog,
          registry: widget.registry,
          availableInstances: {
            for (final i in widget.registry.store.instances)
              if (i.enabled && widget.registry.packages.isEnabled(i.pluginId))
                i.id,
          },
        ),
      ),
    );
    if (!mounted) return;
    if (selected != null) await _run(selected);
    if (!mounted) return;
    if (_selected.isNotEmpty &&
        !widget.library.mixedSchemes.any((s) => s.id == _selected)) {
      await _run('');
    }
    if (!mounted) return;
    setState(() {
      _managing = false;
      _sessions.removeWhere(
        (id, _) =>
            id.isNotEmpty &&
            !widget.library.mixedSchemes.any((s) => s.id == id),
      );
    });
  }

  @override
  void dispose() {
    _metadataCancellation?.cancel();
    widget.library.removeListener(_libraryChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          const SizedBox(width: 12),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.library,
              builder: (context, _) => DropdownButton<String>(
                key: const ValueKey('mixed-scheme-switch'),
                value: widget.library.mixedSchemes.any((s) => s.id == _selected)
                    ? _selected
                    : '',
                isExpanded: true,
                underline: const SizedBox(),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(ht('hMixedSchemeDefault')),
                  ),
                  for (final scheme in widget.library.mixedSchemes)
                    DropdownMenuItem(
                      value: scheme.id,
                      child: Text(scheme.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _managing
                    ? null
                    : (id) {
                        if (id != null) unawaited(_run(id));
                      },
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('mixed-scheme-manage'),
            tooltip: ht('hMixedSchemeLibrary'),
            onPressed: _managing ? null : _manage,
            icon: const HostActionIcon(null, Icons.bookmarks_outlined),
          ),
        ],
      ),
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            for (final entry in _sessions.entries)
              Offstage(
                key: ValueKey('mixed-session:${entry.key}'),
                offstage: entry.key != _selected,
                child: TickerMode(
                  enabled: !_managing && entry.key == _selected,
                  child: MixedCreatorBrowser(
                    widget.registry,
                    widget.library,
                    scheme: entry.value,
                    onManage: _manage,
                    enabled: !_managing && entry.key == _selected,
                    onSpecifications: (values) =>
                        _specifications.addAll(values),
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

class _MixedSchemeLibrary extends StatelessWidget {
  const _MixedSchemeLibrary({
    required this.library,
    required this.draft,
    required this.defaultDraft,
    required this.streams,
    required this.availableInstances,
    required this.errors,
    required this.catalog,
    required this.registry,
  });
  final CreatorLibraryStore library;
  final MixedBrowseScheme draft;
  final MixedBrowseScheme Function() defaultDraft;
  final Map<String, List<CreatorWorkStream>> streams;
  final Set<String> availableInstances;
  final Map<String, Object> errors;
  final MixedParticipationCatalog catalog;
  final SourceRegistry registry;
  Future<void> _edit(
    BuildContext context,
    MixedBrowseScheme scheme, {
    bool isDefault = false,
  }) async {
    final edited = await Navigator.of(context).push<MixedBrowseSchemeEdit>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: library,
          builder: (context, _) => MixedBrowseSchemeEditor(
            scheme: scheme,
            creators: library.items,
            streams: {
              for (final c in library.items)
                for (final a in c.accounts)
                  mixedMemberKey(c.id, a.id):
                      catalog
                          .instances[a.instanceId]
                          ?.creatorIntegration
                          .streams ??
                      [],
            },
            availableInstances: availableInstances,
            isDefault: isDefault,
            catalog: catalog,
            onLink: (c, a) async {
              await editCreatorAccount(
                context,
                registry.creatorMapping(library),
                c.id,
                account: a,
              );
            },
          ),
        ),
      ),
    );
    if (edited == null) return;
    try {
      if (isDefault) {
        await library.saveMixedDefaultDraft(
          edited,
          authorChanges: edited.authorChanges,
          accountChanges: edited.accountChanges,
          streamChanges: edited.streamChanges,
          expectedAccounts: edited.expectedAccounts,
        );
      } else {
        await library.saveMixedScheme(
          edited,
          expectedAccounts: edited.expectedAccounts,
        );
      }
    } catch (error) {
      if (context.mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  bool _available(MixedBrowseMember m) =>
      availableInstances.contains(m.instanceId) &&
      library.items.any(
        (c) => c.accounts.any(
          (a) =>
              m.matches(c.id, a.id, a.instanceId, a.creatorId) &&
              !['conflict', 'identity_changed'].contains(a.status),
        ),
      ) &&
      m.streams.isNotEmpty &&
      m.streams.every((id) => streams[m.key]?.any((s) => s.id == id) == true);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(ht('hMixedSchemeLibrary')),
      actions: [
        IconButton(
          key: const ValueKey('mixed-scheme-create'),
          tooltip: ht('hMixedSchemeNew'),
          icon: const HostActionIcon(null, Icons.add),
          onPressed: () => _edit(context, draft.copy(id: creatorUuid())),
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: library,
      builder: (context, _) => ListView(
        children: [
          ListTile(title: Text(ht('hMixedSchemeLocalHint'))),
          for (final entry in errors.entries)
            ListTile(
              title: Text(entry.key),
              subtitle: Text(sourceError(entry.value)),
            ),
          ListTile(
            key: const ValueKey('mixed-scheme-details:default'),
            title: Text(ht('hMixedSchemeDefault')),
            subtitle: Text(ht('hMixedSchemeDefaultHint')),
            onTap: () => _edit(context, defaultDraft(), isDefault: true),
            trailing: IconButton(
              key: const ValueKey('mixed-scheme-run:default'),
              tooltip: ht('hMixedSchemeRun'),
              icon: const HostActionIcon(null, Icons.play_arrow_outlined),
              onPressed: () => Navigator.pop(context, ''),
            ),
          ),
          for (final scheme in library.mixedSchemes)
            Card(
              child: Column(
                children: [
                  ListTile(
                    key: ValueKey('mixed-scheme-details:${scheme.id}'),
                    title: Text(scheme.name),
                    onTap: () => _edit(context, scheme),
                    subtitle: Text(
                      scheme.members.every(_available) &&
                              scheme.members.isNotEmpty
                          ? ht('hMixedSchemeFixedMembers')
                          : ht('hMixedSchemeUnavailable'),
                    ),
                    trailing: IconButton(
                      key: ValueKey('mixed-scheme-run:${scheme.id}'),
                      tooltip: ht('hMixedSchemeRun'),
                      icon: const HostActionIcon(
                        null,
                        Icons.play_arrow_outlined,
                      ),
                      onPressed: () => Navigator.pop(context, scheme.id),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        key: ValueKey('mixed-scheme-edit:${scheme.id}'),
                        tooltip: ht('hMixedSchemeEdit'),
                        icon: const HostActionIcon(null, Icons.edit_outlined),
                        onPressed: () => _edit(context, scheme),
                      ),
                      IconButton(
                        key: ValueKey('mixed-scheme-copy:${scheme.id}'),
                        tooltip: ht('hSavedSearchCopy'),
                        icon: const HostActionIcon(null, Icons.copy_outlined),
                        onPressed: () =>
                            _edit(context, scheme.copy(id: creatorUuid())),
                      ),
                      IconButton(
                        key: ValueKey('mixed-scheme-delete:${scheme.id}'),
                        tooltip: ht('hDelete420'),
                        icon: const HostActionIcon(null, Icons.delete_outline),
                        onPressed: () async {
                          try {
                            await library.deleteMixedScheme(scheme.id);
                          } catch (error) {
                            if (context.mounted) {
                              showWowToast(
                                context,
                                sourceError(error),
                                tone: WowToastTone.error,
                              );
                            }
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
