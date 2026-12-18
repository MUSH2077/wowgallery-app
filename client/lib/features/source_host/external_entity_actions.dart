import 'source_identity_icon.dart';
import '../../core/host_strings.dart';
import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../library/external_entity.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_containers.dart';
import 'action_surface_resolver.dart';
import 'gallery_controls.dart';
import 'source_widgets.dart';
import 'source_branding.dart';
import '../../shared/widgets/wow_toast.dart';

class GalleryEntityMenu extends StatelessWidget {
  const GalleryEntityMenu(
    this.registry,
    this.entity, {
    required this.items,
    required this.onSelected,
    this.liveItems,
    super.key,
  });
  final SourceRegistry registry;
  final ExternalEntity? entity;
  final List<PopupMenuEntry<String>> items;
  final Widget? liveItems;
  final ValueChanged<String> onSelected;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return IconButton(
      tooltip: entity?.target == 'creator'
          ? ht('hCreatorMenu698')
          : ht('hWorkMenu689'),
      onPressed: () => showGalleryEntityMenu(
        context,
        registry,
        entity,
        items: items,
        liveItems: liveItems,
        onSelected: onSelected,
      ),
      icon: const Icon(Icons.more_horiz),
    );
  }
}

const _openCardDetails = Object();

Future<void> showGalleryEntityMenu(
  BuildContext context,
  SourceRegistry registry,
  ExternalEntity? entity, {
  required List<PopupMenuEntry<String>> items,
  required ValueChanged<String> onSelected,
  Widget? liveItems,
  bool Function()? isCurrent,
}) async {
  final selected = await showWowActionSheet<Object>(
    context: context,
    builder: (_) => _EntityMenu(registry, entity, items, liveItems),
  );
  if (selected == null || !context.mounted || isCurrent?.call() == false) {
    return;
  }
  if (selected is String) {
    onSelected(selected);
    return;
  }
  if (entity == null) return;
  final choice = selected as (SourceInstance, SourceExternalAction);
  await showGalleryExternalAction(
    context,
    registry,
    entity,
    choice,
    isCurrent: isCurrent,
  );
}

/// Opens the existing branded form after the caller closes its preview.
Future<void> showGalleryExternalAction(
  BuildContext context,
  SourceRegistry registry,
  ExternalEntity entity,
  (SourceInstance, SourceExternalAction) choice, {
  bool Function()? isCurrent,
}) async {
  if (!context.mounted || isCurrent?.call() == false) return;
  final brand = (await registry.packages.active(
    choice.$1.pluginId,
  ))?.manifest.branding;
  if (!context.mounted || isCurrent?.call() == false) return;
  await showWowFormSheet<void>(
    context: context,
    builder: (context) => Theme(
      data: applySourceBranding(Theme.of(context), brand),
      child: _ExternalForm(registry, choice.$1, choice.$2, entity),
    ),
  );
}

/// Explicit action metadata shared by list menus and opt-in card icon grids.
class GalleryEntityAction extends PopupMenuItem<String> {
  GalleryEntityAction({
    super.key,
    required super.value,
    required this.icon,
    required this.label,
    super.enabled = true,
    this.selected = false,
    this.countKey,
    this.domain,
  }) : super(
         child: Row(
           children: [
             icon,
             const SizedBox(width: 8),
             Flexible(child: Text(label)),
           ],
         ),
       );
  final Widget icon;
  final String label;
  final bool selected;
  final String? countKey;
  final ActionDomain? domain;
}

class _CardIconActions extends InheritedWidget {
  const _CardIconActions({
    required this.policy,
    required this.hasExternalOrFailures,
    required this.openMore,
    required this.onChosen,
    required super.child,
  });
  final SourceActionPolicy? policy;
  final bool hasExternalOrFailures;
  final ValueChanged<List<ActionDomainGroup>> openMore;
  final ValueChanged<Object> onChosen;
  static _CardIconActions? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CardIconActions>();
  @override
  bool updateShouldNotify(_CardIconActions oldWidget) =>
      policy != oldWidget.policy ||
      hasExternalOrFailures != oldWidget.hasExternalOrFailures ||
      onChosen != oldWidget.onChosen;
}

Widget _actionButton({
  Key? key,
  required String label,
  required Widget icon,
  required VoidCallback? onPressed,
  bool selected = false,
}) => IconButton(
  key: key,
  tooltip: label,
  isSelected: selected,
  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
  onPressed: onPressed,
  icon: Opacity(opacity: onPressed == null ? .38 : 1, child: icon),
);

List<WowActionEntry> _entriesFromPopupItems(
  List<PopupMenuEntry<String>> items, {
  bool includeOpenDetails = false,
}) {
  final result = <WowActionEntry>[];
  if (includeOpenDetails) {
    result.add(
      WowActionEntry(
        id: 'open-details',
        label: ht('hCardPreviewOpen'),
        icon: const Icon(Icons.open_in_new),
        domain: ActionDomain.media,
        tier: ActionTier.primary,
        value: _openCardDetails,
        buttonKey: const Key('card-preview-open'),
      ),
    );
  }
  var siteInteractionIndex = 0;
  for (final item in items.whereType<GalleryEntityAction>()) {
    final id = item.value ?? '';
    final index = id.startsWith('interaction:') ? siteInteractionIndex++ : 0;
    result.add(
      WowActionEntry(
        id: id,
        label: item.label,
        icon: item.icon,
        domain: item.domain ?? ActionSurfaceResolver.domainForId(id),
        tier: ActionSurfaceResolver.defaultTierForId(
          id,
          siteInteractionIndex: index,
        ),
        value: item.value,
        enabled: item.enabled,
        selected: item.selected,
        destructive: ActionSurfaceResolver.isDestructiveId(id),
      ),
    );
  }
  return result;
}

class GalleryEntityMenuItems extends StatelessWidget {
  const GalleryEntityMenuItems(this.items, {super.key});
  final List<PopupMenuEntry<String>> items;
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final peek = _CardIconActions.maybeOf(context);
    if (peek != null) {
      final entries = _entriesFromPopupItems(
        items
            .where(
              (item) =>
                  item is! PopupMenuItem<String> ||
                  item.value != 'multi-select',
            )
            .toList(),
        includeOpenDetails: true,
      );
      final resolved = ActionSurfaceResolver.resolvePeek(
        items: entries,
        policy: peek.policy,
      );
      final showMore = resolved.hasOverflow || peek.hasExternalOrFailures;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in resolved.primary)
            _actionButton(
              key: entry.buttonKey,
              label: entry.label,
              icon: entry.icon,
              selected: entry.selected,
              onPressed: entry.enabled && entry.value != null
                  ? () => peek.onChosen(entry.value!)
                  : null,
            ),
          if (showMore)
            _actionButton(
              key: const Key('card-preview-more'),
              label: ht('hActionMore'),
              icon: const Icon(Icons.more_horiz),
              onPressed: () => peek.openMore(resolved.overflowGroups),
            ),
        ],
      );
    }
    final actionItems = items.whereType<GalleryEntityAction>().toList();
    if (actionItems.isNotEmpty) {
      final groups = ActionSurfaceResolver.groupByDomain(
        _entriesFromPopupItems(items),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in groups)
            for (final entry in group.items)
              ListTile(
                title: Row(
                  children: [
                    entry.icon,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        entry.label,
                        style: entry.destructive
                            ? TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              )
                            : null,
                      ),
                    ),
                  ],
                ),
                selected: entry.selected,
                enabled: entry.enabled,
                onTap: entry.enabled
                    ? () => Navigator.pop(context, entry.value)
                    : null,
              ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in items.whereType<PopupMenuItem<String>>())
          ListTile(
            title: item.child,
            enabled: item.enabled,
            onTap: item.enabled
                ? () => Navigator.pop(context, item.value)
                : null,
          ),
      ],
    );
  }
}

/// Compact actions use the same discovery and overflow as the action sheet.
class GalleryWorkPeekActionBar extends StatelessWidget {
  const GalleryWorkPeekActionBar({
    required this.registry,
    required this.entity,
    required this.liveItems,
    required this.onOpen,
    required this.onSelected,
    required this.onExternalAction,
    super.key,
  });

  final SourceRegistry registry;
  final ExternalEntity? entity;
  final Widget liveItems;
  final VoidCallback onOpen;
  final ValueChanged<String> onSelected;
  final ValueChanged<(SourceInstance, SourceExternalAction)> onExternalAction;

  @override
  Widget build(BuildContext context) => _EntityMenu(
    registry,
    entity,
    const [],
    liveItems,
    onPeekChosen: (value) {
      if (identical(value, _openCardDetails)) {
        onOpen();
      } else if (value is String) {
        onSelected(value);
      } else if (value is (SourceInstance, SourceExternalAction)) {
        onExternalAction(value);
      }
    },
  );
}

class _EntityMenu extends StatefulWidget {
  const _EntityMenu(
    this.registry,
    this.entity,
    this.items,
    this.liveItems, {
    this.onPeekChosen,
  });
  final SourceRegistry registry;
  final ExternalEntity? entity;
  final List<PopupMenuEntry<String>> items;
  final Widget? liveItems;
  final ValueChanged<Object>? onPeekChosen;
  @override
  State<_EntityMenu> createState() => _EntityMenuState();
}

class _EntityMenuState extends State<_EntityMenu> {
  final _cancellation = PluginCancellation();
  final _targets = <(SourceInstance, String)>[];
  final _failures = <String, Object>{};
  bool _loading = true;
  int _generation = 0;
  Route<Object?>? _moreRoute;

  void _choosePeek(Object value) => widget.onPeekChosen?.call(value);
  @override
  void initState() {
    super.initState();
    _discover();
  }

  Future<void> _discover() async {
    final entity = widget.entity;
    if (entity == null) {
      setState(() => _loading = false);
      return;
    }
    final generation = ++_generation;
    setState(() => _loading = true);
    final targets = <(SourceInstance, String)>[];
    final failures = <String, Object>{};
    final candidates = widget.registry.store.instances.where(
      (s) =>
          s.enabled &&
          s.id != entity.ref.instanceId &&
          s.role == SourcePluginRole.content &&
          widget.registry.packages.isEnabled(s.pluginId),
    );
    // Menu discovery is local only. A live declaration can contact the
    // server, even if the user never chooses a prepare/submit operation.
    final manifests = <String, Future<bool>>{};
    for (final instance in candidates) {
      final registry = widget.registry;
      final scope = registry.browseSessionContext(instance.id);
      try {
        final cached = registry.cachedDescription(instance.id);
        if (cached != null) {
          if (_externalActions(cached, entity.target).isEmpty) continue;
        } else {
          final candidate = await manifests.putIfAbsent(
            instance.pluginId,
            () async {
              final package = await registry.packages.inspect(
                instance.pluginId,
              );
              return package?.manifest.requiredHostCapabilities.contains(
                    'entity.externalActions',
                  ) ==
                  true;
            },
          );
          if (!candidate) continue;
        }
        if (scope == registry.browseSessionContext(instance.id)) {
          targets.add((instance, scope));
        }
      } catch (error) {
        if (_cancellation.isCancelled) return;
        failures[instance.name] = error;
      }
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _targets
        ..clear()
        ..addAll(targets);
      _failures
        ..clear()
        ..addAll(failures);
      _loading = false;
    });
  }

  Future<void> _openMoreSheet(List<ActionDomainGroup> overflowGroups) async {
    final chosen = await showWowActionSheet<Object>(
      context: context,
      builder: (sheetContext) {
        _moreRoute = ModalRoute.of(sheetContext);
        final sections = <WowActionSection>[
          for (final group in overflowGroups)
            WowActionSection(
              title: ActionSurfaceResolver.domainTitle(group.domain),
              destructive: group.domain == ActionDomain.moderation,
              children: [
                for (final entry in group.items)
                  ListTile(
                    leading: entry.icon,
                    title: Text(
                      entry.label,
                      style: entry.destructive
                          ? TextStyle(
                              color: Theme.of(sheetContext).colorScheme.error,
                            )
                          : null,
                    ),
                    selected: entry.selected,
                    enabled: entry.enabled,
                    onTap: entry.enabled
                        ? () => Navigator.pop(sheetContext, entry.value)
                        : null,
                  ),
              ],
            ),
          if (_targets.isNotEmpty)
            WowActionSection(
              title: ActionSurfaceResolver.domainTitle(ActionDomain.external),
              children: [
                for (final (instance, scope) in _targets)
                  _ExternalTarget(
                    widget.registry,
                    instance,
                    scope,
                    widget.entity!.target,
                    key: ValueKey((instance.id, scope)),
                  ),
              ],
            ),
          if (_failures.isNotEmpty)
            WowActionSection(
              children: [
                for (final failure in _failures.entries)
                  ListTile(
                    title: Text(
                      ht('hCouldNotLoadAvailableActions31', [failure.key]),
                    ),
                    subtitle: Text(sourceError(failure.value)),
                    trailing: TextButton(
                      onPressed: _loading
                          ? null
                          : () {
                              Navigator.pop(sheetContext);
                              _discover();
                            },
                      child: Text(ht('hRetry659')),
                    ),
                  ),
              ],
            ),
        ];
        return WowActionSheet(title: ht('hActionMore'), sections: sections);
      },
    );
    _moreRoute = null;
    if (chosen != null && mounted) _choosePeek(chosen);
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final policy = widget.entity == null
        ? null
        : widget.registry
              .cachedDescription(widget.entity!.ref.instanceId)
              ?.presentation
              .actionPolicy;
    final onChosen = widget.onPeekChosen;
    if (onChosen != null) {
      return _CardIconActions(
        policy: policy,
        hasExternalOrFailures: _targets.isNotEmpty || _failures.isNotEmpty,
        openMore: _openMoreSheet,
        onChosen: _choosePeek,
        child: widget.liveItems ?? GalleryEntityMenuItems(widget.items),
      );
    }
    final hasAnyPrimary = widget.liveItems != null || widget.items.isNotEmpty;
    final sections = <WowActionSection>[
      if (hasAnyPrimary)
        WowActionSection(
          children: [widget.liveItems ?? GalleryEntityMenuItems(widget.items)],
        ),
      if (_targets.isNotEmpty)
        WowActionSection(
          title: ActionSurfaceResolver.domainTitle(ActionDomain.external),
          children: [
            for (final (instance, scope) in _targets)
              _ExternalTarget(
                widget.registry,
                instance,
                scope,
                widget.entity!.target,
                key: ValueKey((instance.id, scope)),
              ),
          ],
        ),
      if (_failures.isNotEmpty)
        WowActionSection(
          children: [
            for (final failure in _failures.entries)
              ListTile(
                title: Text(
                  ht('hCouldNotLoadAvailableActions31', [failure.key]),
                ),
                subtitle: Text(sourceError(failure.value)),
                trailing: TextButton(
                  onPressed: _loading ? null : _discover,
                  child: Text(ht('hRetry659')),
                ),
              ),
          ],
        ),
      if (!_loading && !hasAnyPrimary && _targets.isEmpty && _failures.isEmpty)
        WowActionSection(
          children: [ListTile(title: Text(ht('hNoActionsAvailable')))],
        ),
    ];
    return WowActionSheet(
      header: _loading ? const LinearProgressIndicator() : null,
      sections: sections,
    );
  }

  @override
  void dispose() {
    _cancellation.cancel();
    final overflow = _moreRoute;
    if (overflow?.isActive == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (overflow!.isActive) overflow.navigator?.removeRoute(overflow);
      });
    }
    super.dispose();
  }
}

List<SourceExternalAction> _externalActions(
  SourceDescription description,
  String target,
) => [
  for (final action in description.externalActions)
    if (action.target == target &&
        description.capabilities.supports(action.prepare) &&
        (action.submit == null ||
            description.capabilities.supports(action.submit!)))
      action,
];

class _ExternalTarget extends StatefulWidget {
  const _ExternalTarget(
    this.registry,
    this.instance,
    this.scope,
    this.target, {
    super.key,
  });
  final SourceRegistry registry;
  final SourceInstance instance;
  final String scope, target;
  @override
  State<_ExternalTarget> createState() => _ExternalTargetState();
}

class _ExternalTargetState extends State<_ExternalTarget> {
  final _token = PluginCancellation();
  SourceDescription? _resolved;
  Object? _failure;
  bool _busy = false;

  bool get _current =>
      mounted &&
      !_token.isCancelled &&
      widget.scope == widget.registry.browseSessionContext(widget.instance.id);

  Future<void> _load() async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final value = await widget.registry.descriptionFor(
        widget.instance.id,
        cancellation: _token,
      );
      if (_current) _resolved = value;
    } catch (error) {
      if (_current) _failure = error;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_current) return const SizedBox.shrink();
    final instance = widget.instance;
    final description =
        widget.registry.cachedDescription(instance.id) ?? _resolved;
    if (description == null) {
      return ListTile(
        leading: SourceIdentityIcon(instance.id),
        title: Text(
          _failure == null
              ? instance.name
              : ht('hCouldNotLoadAvailableActions31', [instance.name]),
        ),
        subtitle: _failure == null ? null : Text(sourceError(_failure!)),
        trailing: _busy
            ? const CircularProgressIndicator()
            : _failure == null
            ? const Icon(Icons.chevron_right)
            : TextButton(onPressed: _load, child: Text(ht('hRetry659'))),
        onTap: _busy ? null : _load,
      );
    }
    final actions = _externalActions(description, widget.target);
    if (actions.isEmpty) {
      return ListTile(
        title: Text(instance.name),
        subtitle: Text(ht('hNoActionsAvailable')),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action in actions)
          ListTile(
            leading: SourceIdentityIcon(instance.id),
            title: Text(action.label),
            subtitle: Text(instance.name),
            onTap: () {
              if (_current) Navigator.pop(context, (instance, action));
            },
          ),
      ],
    );
  }

  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }
}

class _ExternalForm extends StatefulWidget {
  const _ExternalForm(this.registry, this.instance, this.action, this.entity);
  final SourceRegistry registry;
  final SourceInstance instance;
  final SourceExternalAction action;
  final ExternalEntity entity;
  @override
  State<_ExternalForm> createState() => _ExternalFormState();
}

class _ExternalFormState extends State<_ExternalForm> {
  final _cancellation = PluginCancellation();
  Map<String, dynamic>? _rawPrepared;
  Map<String, dynamic>? get _prepared => _rawPrepared == null
      ? null
      : widget.registry.presentUi(widget.instance.id, _rawPrepared!);
  PreparedExternalAction? _session;
  Map<String, dynamic> _values = {};
  Object? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _cancellation.cancel();
    super.dispose();
  }

  Future<void> _prepare() async {
    setState(() {
      _error = null;
    });
    try {
      final value = await widget.registry.prepareExternal(
        widget.instance.id,
        widget.action.id,
        widget.entity,
        cancellation: _cancellation,
      );
      if (mounted) {
        setState(() {
          _session = value;
          _rawPrepared = value.form;
          _values = jsonMap(value.form['defaults']);
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      for (final field in jsonMaps(_prepared?['fields'])) {
        if (field['required'] == true &&
            '${_values[field['key']] ?? ''}'.trim().isEmpty) {
          throw FormatException(ht('hEnter388', [field['label']]));
        }
      }
      await widget.registry.submitExternal(_session!, _values);
      if (mounted) {
        showWowToast(context, ht('hSubmittedTo587', [widget.instance.name]));
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.cloud_outlined),
              title: Text(
                '${widget.instance.name} · ${widget.registry.cachedDescription(widget.instance.id)?.externalActions.where((v) => v.id == widget.action.id).firstOrNull?.label ?? widget.action.label}',
              ),
              subtitle: Text(
                widget.entity.target == 'creator'
                    ? ht('hTargetCreators190')
                    : ht('hTargetWorks189'),
              ),
            ),
            if (_prepared == null && _error == null || _busy)
              const LinearProgressIndicator(),
            if (_error != null)
              SourceFailure(
                _error!,
                retry: _prepared == null ? _prepare : null,
              ),
            if (_prepared?['message'] != null)
              ListTile(title: Text('${_prepared!['message']}')),
            if (_prepared != null)
              GalleryFields(
                fields: jsonMaps(_prepared!['fields']),
                values: _values,
                onChanged: _busy
                    ? (_, _) {}
                    : (key, value) => setState(() => _values[key] = value),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: Text(ht('hClose222')),
                ),
                if (widget.action.submit != null)
                  FilledButton(
                    onPressed:
                        _busy ||
                            _prepared == null ||
                            _prepared!['unavailableReason'] != null
                        ? null
                        : _submit,
                    child: Text(ht('hSubmit478')),
                  ),
              ],
            ),
            if (_prepared?['unavailableReason'] != null)
              Text('${_prepared!['unavailableReason']}'),
          ],
        ),
      ),
    );
  }
}
