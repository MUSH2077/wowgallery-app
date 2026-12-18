import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/mixed_browse_scheme.dart';
import '../../plugins/mixed_participation.dart';
import '../../shared/widgets/host_action_theme.dart';
import 'mixed_participant_picker.dart';
import 'settings_summary.dart';

/// Only explicit edits are applied to the dynamic default selection.
class MixedBrowseSchemeEdit extends MixedBrowseScheme {
  MixedBrowseSchemeEdit(
    MixedBrowseScheme scheme,
    this.authorChanges,
    this.accountChanges,
    this.streamChanges,
    this.expectedAccounts,
  ) : super(
        id: scheme.id,
        name: scheme.name,
        members: scheme.members,
        sort: scheme.sort,
        mediaRange: scheme.mediaRange,
      );
  final Map<String, bool> authorChanges, accountChanges;
  final Set<String> streamChanges;
  final List<MixedAccountSnapshot> expectedAccounts;
}

/// Local draft; searching and expanding never request source content.
class MixedBrowseSchemeEditor extends StatefulWidget {
  const MixedBrowseSchemeEditor({
    required this.scheme,
    required this.creators,
    required this.streams,
    required this.availableInstances,
    required this.catalog,
    this.isDefault = false,
    this.onLink,
    super.key,
  });
  final MixedBrowseScheme scheme;
  final List<LibraryCreator> creators;
  final Map<String, List<CreatorWorkStream>> streams;
  final Set<String> availableInstances;
  final MixedParticipationCatalog catalog;
  final bool isDefault;
  final Future<void> Function(LibraryCreator, CreatorAccount)? onLink;
  @override
  State<MixedBrowseSchemeEditor> createState() =>
      _MixedBrowseSchemeEditorState();
}

class _MixedBrowseSchemeEditorState extends State<MixedBrowseSchemeEditor> {
  late final _name = TextEditingController(text: widget.scheme.name);
  late final _members = {for (final m in widget.scheme.members) m.key: m};
  final _authorChanges = <String, bool>{}, _accountChanges = <String, bool>{};
  final _streamChanges = <String>{};
  final _expectedAccounts = <String, MixedAccountSnapshot>{};
  late String _sort = widget.scheme.sort, _media = widget.scheme.mediaRange;
  String? _error;

  MixedBrowseMember _member(LibraryCreator c, CreatorAccount a) =>
      MixedBrowseMember(
        creatorId: c.id,
        accountId: a.id,
        instanceId: a.instanceId,
        remoteId: a.creatorId,
        name: '${c.name} · ${a.name}',
        streams: (widget.streams[mixedMemberKey(c.id, a.id)] ?? [])
            .map((s) => s.id)
            .toList(),
      );
  bool _selected(LibraryCreator c, CreatorAccount a) =>
      _members[mixedMemberKey(c.id, a.id)]?.matches(
        c.id,
        a.id,
        a.instanceId,
        a.creatorId,
      ) ==
      true;
  bool _visible(MixedBrowseMember m) => widget.creators.any(
    (c) => c.accounts.any(
      (a) =>
          m.matches(c.id, a.id, a.instanceId, a.creatorId) &&
          widget.catalog.describe(a).visible,
    ),
  );
  void _save() {
    if (_name.text.trim().isEmpty || _name.text.trim().length > 80) {
      setState(() => _error = ht('hMixedSchemeNameRequired'));
      return;
    }
    Navigator.pop(
      context,
      MixedBrowseSchemeEdit(
        widget.scheme.copy(
          name: _name.text,
          sort: _sort,
          mediaRange: _media,
          members: _members.values.toList(),
        ),
        Map.of(_authorChanges),
        Map.of(_accountChanges),
        Set.of(_streamChanges),
        _expectedAccounts.values.toList(),
      ),
    );
  }

  Widget? _streams(LibraryCreator c, CreatorAccount a) {
    final saved = _members[mixedMemberKey(c.id, a.id)];
    if (saved == null) return null;
    final streams = widget.streams[saved.key] ?? <CreatorWorkStream>[];
    return Padding(
      padding: const EdgeInsets.only(left: 24),
      child: Column(
        children: [
          for (final id in {...saved.streams, ...streams.map((s) => s.id)})
            CheckboxListTile(
              title: Text(
                hostLabel(
                  streams.where((s) => s.id == id).firstOrNull?.label ?? id,
                ),
              ),
              subtitle: streams.any((s) => s.id == id)
                  ? null
                  : Text(ht('hMixedSchemeUnavailable')),
              value: saved.streams.contains(id),
              onChanged: (value) => setState(() {
                _streamChanges.add(saved.key);
                _expectedAccounts[a.id] = (creatorId: c.id, account: a);
                _members[saved.key] = saved.withStreams([
                  ...saved.streams.where((s) => s != id),
                  if (value == true) id,
                ]);
              }),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.scheme.name, overflow: TextOverflow.ellipsis),
      actions: [
        SettingsHelpAction([
          ht(
            widget.isDefault
                ? 'hMixedSchemeDefaultHint'
                : 'hMixedSchemeFixedMembers',
          ),
        ]),
        IconButton(
          key: const ValueKey('mixed-scheme-save'),
          tooltip: ht('hSave44'),
          onPressed: _save,
          icon: const HostActionIcon(null, Icons.save_outlined),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!widget.isDefault)
          TextField(
            key: const ValueKey('mixed-scheme-name'),
            controller: _name,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: ht('hMixedSchemeName'),
              errorText: _error,
            ),
          ),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _sort,
          decoration: InputDecoration(labelText: ht('hSortLoadedWorksOnly280')),
          items: [
            for (final entry in {
              'newest': ht('hNewestFirst438'),
              'oldest': ht('hOldestFirst437'),
              'arrival': ht('hLoadOrder268'),
              'balanced': ht('hAuthorBalancedOrder'),
            }.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (v) => setState(() => _sort = v!),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _media,
          decoration: InputDecoration(
            labelText: ht('hMediaScopeLoadedResults343'),
          ),
          items: [
            for (final entry in {
              'image': ht('hImage500'),
              'video': ht('hVideo447'),
              'all': ht('hAll400'),
            }.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (v) => setState(() => _media = v!),
        ),
        const SizedBox(height: 24),
        MixedParticipantPicker(
          creators: widget.creators,
          catalog: widget.catalog,
          isSelected: _selected,
          onChanged: (c, accounts, value, {required bool author}) async =>
              setState(() {
                if (value) {
                  for (final a in c.accounts.where(
                    (a) =>
                        widget.catalog.describe(a).selectable &&
                        !_selected(c, a) &&
                        !accounts.any((target) => target.id == a.id),
                  )) {
                    _accountChanges[a.id] = false;
                    _expectedAccounts[a.id] = (creatorId: c.id, account: a);
                  }
                }
                if (author || value) {
                  _authorChanges[c.id] = value;
                }
                for (final a in accounts) {
                  final member = _member(c, a);
                  _accountChanges[a.id] = value;
                  _expectedAccounts[a.id] = (creatorId: c.id, account: a);
                  if (value) {
                    if (!_selected(c, a)) _members[member.key] = member;
                  } else {
                    _members.remove(member.key);
                  }
                }
              }),
          accountDetails: _streams,
          onLink: widget.onLink,
        ),
        if (_members.values.any((m) => !_visible(m)))
          ExpansionTile(
            title: Text(ht('hMixedUnavailableMembers')),
            children: [
              for (final m
                  in _members.values.where((m) => !_visible(m)).toList())
                ListTile(
                  title: Text(m.name),
                  subtitle: Text(ht('hMixedSchemeUnavailable')),
                  trailing: IconButton(
                    tooltip: ht('hSavedSearchRemoveSource'),
                    icon: const HostActionIcon(
                      null,
                      Icons.remove_circle_outline,
                    ),
                    onPressed: () => setState(() {
                      _members.remove(m.key);
                      _accountChanges[m.accountId] = false;
                    }),
                  ),
                ),
            ],
          ),
      ],
    ),
  );
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }
}
