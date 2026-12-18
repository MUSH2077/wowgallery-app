import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/mixed_participation.dart';
import '../../plugins/mixed_browse_scheme.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

class MixedParticipantLoader extends StatefulWidget {
  const MixedParticipantLoader(
    this.registry, {
    required this.builder,
    super.key,
  });
  final SourceRegistry registry;
  final Widget Function(MixedParticipationCatalog) builder;
  @override
  State<MixedParticipantLoader> createState() => _MixedParticipantLoaderState();
}

class _MixedParticipantLoaderState extends State<MixedParticipantLoader> {
  PluginCancellation? _cancellation;
  late Future<MixedParticipationCatalog> _catalog;
  late String _context;
  String _signature() => [
    widget.registry.packages.activationRevision,
    for (final source in widget.registry.store.instances)
      widget.registry.browseSessionContext(source.id),
  ].join('|');
  void _load() {
    _cancellation?.cancel();
    _context = _signature();
    _catalog = MixedParticipationCatalog.load(
      widget.registry,
      cancellation: _cancellation = PluginCancellation(),
    );
  }

  void _changed() {
    if (_context != _signature()) setState(_load);
  }

  @override
  void initState() {
    super.initState();
    _load();
    widget.registry.store.addListener(_changed);
    widget.registry.gallery.addListener(_changed);
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<MixedParticipationCatalog>(
        future: _catalog,
        builder: (context, state) =>
            state.connectionState != ConnectionState.done
            ? const LinearProgressIndicator()
            : state.hasError
            ? SourceFailure(state.error!, retry: () => setState(_load))
            : widget.builder(state.requireData),
      );
  @override
  void dispose() {
    _cancellation?.cancel();
    widget.registry.store.removeListener(_changed);
    widget.registry.gallery.removeListener(_changed);
    super.dispose();
  }
}

typedef MixedParticipantChange =
    Future<void> Function(
      LibraryCreator creator,
      List<CreatorAccount> accounts,
      bool selected, {
      required bool author,
    });

/// Shared presentation; the caller owns live preferences or a local draft.
class MixedParticipantPicker extends StatefulWidget {
  const MixedParticipantPicker({
    required this.creators,
    required this.catalog,
    required this.isSelected,
    required this.onChanged,
    this.accountDetails,
    this.onLink,
    this.onIncludeAll,
    super.key,
  });
  final List<LibraryCreator> creators;
  final MixedParticipationCatalog catalog;
  final bool Function(LibraryCreator, CreatorAccount) isSelected;
  final MixedParticipantChange onChanged;
  final Widget? Function(LibraryCreator, CreatorAccount)? accountDetails;
  final Future<void> Function(LibraryCreator, CreatorAccount)? onLink;
  final Future<void> Function()? onIncludeAll;
  @override
  State<MixedParticipantPicker> createState() => _MixedParticipantPickerState();
}

class _MixedParticipantPickerState extends State<MixedParticipantPicker> {
  final _search = TextEditingController();
  final _expanded = <String>{};
  bool _busy = false;
  String get _query => _search.text.trim().toLowerCase();
  String _accountTerms(CreatorAccount a) =>
      '${a.name} ${a.accountId} ${a.creatorId} ${a.url} ${widget.catalog.describe(a).sourceName}'
          .toLowerCase();
  bool _authorMatches(LibraryCreator c) =>
      [c.name, ...c.aliases].join(' ').toLowerCase().contains(_query);

  Future<void> _change(
    LibraryCreator c,
    List<CreatorAccount> accounts,
    bool value, {
    required bool author,
  }) => _perform(() => widget.onChanged(c, accounts, value, author: author));

  Future<void> _perform(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _status(MixedParticipationStatus status) => switch (status) {
    MixedParticipationStatus.ready => null,
    MixedParticipationStatus.unbound => ht('hMixedUnbound'),
    MixedParticipationStatus.signIn => ht('hOpsSignInRequired'),
    MixedParticipationStatus.disabled => ht('hOpsSourceDisabled'),
    MixedParticipationStatus.conflict => ht('hMixedUnavailable'),
    MixedParticipationStatus.unknown => ht('hMixedPendingConfirmation'),
    MixedParticipationStatus.unsupported => ht('hMixedUnsupported'),
  };

  Widget _account(LibraryCreator c, CreatorAccount a) {
    final info = widget.catalog.describe(a);
    final selected = widget.isSelected(c, a);
    final state = _status(info.status);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: CheckboxListTile(
                key: ValueKey('mixed-member:${mixedMemberKey(c.id, a.id)}'),
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(a.name.isEmpty ? a.creatorId : a.name),
                subtitle: Text(
                  [
                    info.sourceName,
                    if (state != null) state,
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
                value: selected,
                onChanged: _busy || (!info.selectable && !selected)
                    ? null
                    : (v) => _change(c, [a], v == true, author: false),
              ),
            ),
            IconButton(
              tooltip: ht('hMixedAccountDetails'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  scrollable: true,
                  title: Text(a.name),
                  content: SelectableText(a.url.isEmpty ? a.creatorId : a.url),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(ht('hClose222')),
                    ),
                  ],
                ),
              ),
              icon: const Icon(Icons.info_outline),
            ),
          ],
        ),
        if (info.status == MixedParticipationStatus.unbound &&
            widget.onLink != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => _perform(() => widget.onLink!(c, a)),
              child: Text(ht('hMixedBindAccount')),
            ),
          ),
        if (selected && widget.accountDetails != null)
          ?widget.accountDetails!(c, a),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = [
      for (final c in widget.creators)
        (
          creator: c,
          accounts: c.accounts
              .where(
                (a) =>
                    widget.catalog.describe(a).visible &&
                    (_query.isEmpty ||
                        _authorMatches(c) ||
                        _accountTerms(a).contains(_query)),
              )
              .toList(),
        ),
    ].where((group) => group.accounts.isNotEmpty).toList();
    return Column(
      children: [
        TextField(
          key: const ValueKey('mixed-participant-search'),
          controller: _search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: ht('hMixedParticipantSearch'),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: ht('hOpsClear'),
                    onPressed: () => setState(_search.clear),
                    icon: const Icon(Icons.clear),
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (widget.onIncludeAll != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _busy ? null : () => _perform(widget.onIncludeAll!),
              child: Text(ht('hIncludeAllAccounts90')),
            ),
          ),
        for (final group in groups)
          Builder(
            builder: (context) {
              final c = group.creator;
              final eligible = c.accounts
                  .where((a) => widget.catalog.describe(a).selectable)
                  .toList();
              final selected = eligible
                  .where((a) => widget.isSelected(c, a))
                  .length;
              final expanded = _query.isNotEmpty || _expanded.contains(c.id);
              return Column(
                children: [
                  Row(
                    children: [
                      Checkbox(
                        key: ValueKey('mixed-scheme-author:${c.id}'),
                        tristate: true,
                        semanticLabel: c.name,
                        value: selected == 0
                            ? false
                            : selected == eligible.length
                            ? true
                            : null,
                        onChanged: _busy || eligible.isEmpty
                            ? null
                            : (_) => _change(
                                c,
                                eligible,
                                selected != eligible.length,
                                author: true,
                              ),
                      ),
                      Expanded(
                        child: ListTile(
                          key: ValueKey('mixed-author-expand:${c.id}'),
                          title: Text(c.name),
                          subtitle: Text(
                            ht('hMixedSelectedAccounts', [
                              selected,
                              eligible.length,
                            ]),
                          ),
                          trailing: Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                          ),
                          onTap: () => setState(() {
                            _expanded.contains(c.id)
                                ? _expanded.remove(c.id)
                                : _expanded.add(c.id);
                          }),
                        ),
                      ),
                    ],
                  ),
                  if (expanded)
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Column(
                        children: [
                          for (final a in group.accounts) _account(c, a),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        if (groups.isEmpty) ListTile(title: Text(ht('hNoMatchingCreators340'))),
      ],
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
}
