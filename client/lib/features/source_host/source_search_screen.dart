import 'search_coverage.dart';
import 'search_help.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/global_search_controller.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/source_registry.dart';
import 'global_search_results.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_toast.dart';

/// Plugin-defined single-source search; the home aggregate owns a separate session.
class SourceSearchScreen extends ConsumerStatefulWidget {
  const SourceSearchScreen(
    this.instanceId, {
    this.parameters = const {},
    this.autoSubmit = false,
    this.registry,
    super.key,
  });
  final String instanceId;
  final Map<String, dynamic> parameters;
  final bool autoSubmit;
  final SourceRegistry? registry;
  @override
  ConsumerState<SourceSearchScreen> createState() => _SourceSearchScreenState();
}

class _SourceSearchScreenState extends ConsumerState<SourceSearchScreen> {
  final _discovery = PluginCancellation();
  SourceRegistry? _registry;
  GlobalSearchController? _search;
  Object? _error;
  int? _account;
  Map<String, dynamic> _state = {};
  bool _starting = false;
  SearchGroup get _group => _search!.groups.single;
  String _profile(String object, String? entry) => jsonEncode([object, entry]);
  @override
  void initState() {
    super.initState();
    _trySyncWarmInit();
    unawaited(_start());
  }

  void _trySyncWarmInit() {
    final registry =
        widget.registry ?? ref.read(sourceRegistryProvider).asData?.value;
    if (registry == null) return;
    final cached = registry.cachedDescription(widget.instanceId);
    if (cached == null ||
        !cached.capabilities.supports('search') ||
        cached.search.targets.isEmpty) {
      return;
    }
    try {
      final instance = registry.store.find(widget.instanceId);
      _registry = registry;
      _initSearchWith(registry, instance, cached);
    } catch (_) {
      // Fall back cleanly to async _start().
    }
  }

  void _initSearchWith(
    SourceRegistry registry,
    SourceInstance instance,
    SourceDescription description,
  ) {
    _state = jsonMap(instance.navigation['sourceSearch']);
    final requested =
        widget.parameters['searchObject'] ?? widget.parameters['resultType'];
    final object =
        '${requested ?? (widget.autoSubmit ? 'works' : _state['object'])}';
    final selected = description.search.supports(object)
        ? object
        : description.search.targets.first.id;
    _account = registry.accountVersion(widget.instanceId);
    _search?.removeListener(_changed);
    _search?.dispose();
    _search = GlobalSearchController((id, parameters, token) async {
      final current = await registry.descriptionFor(id, cancellation: token);
      token.check();
      if (!current.capabilities.supports('search') ||
          !current.search.supports('${parameters['searchObject']}')) {
        throw PluginExecutionException(
          ht('hThisAccountDoesNotSupportThisSearch160'),
          code: 'permission',
        );
      }
      if ('${parameters['query']}'.contains('://') &&
          !current.search.acceptsUrlQuery(
            '${parameters['query']}',
            '${parameters['searchObject']}',
          )) {
        throw PluginExecutionException(
          ht('hSelectADirectItemWithASource390'),
          code: 'input',
        );
      }
      _search!.replaceProvider(
        SourceSearchProvider(registry.store.find(id), current),
      );
      return registry.call(
        id,
        'search',
        {...parameters, 'inputMode': 'keyword'}..remove('searchObject'),
        cancellation: token,
      );
    }, previewContextFor: registry.browseSessionContext);
    _prepare(
      SourceSearchProvider(instance, description),
      selected,
      '${widget.parameters['query'] ?? _state['query'] ?? ''}',
      initial: true,
    );
    _search!.addListener(_changed);
    registry.gallery.removeListener(_accountChanged);
    registry.gallery.addListener(_accountChanged);
  }

  Future<void> _start() async {
    if (_starting) return;
    _starting = true;
    final alreadyReady = _search != null;
    if (mounted && !alreadyReady) setState(() => _error = null);
    try {
      final SourceRegistry registry =
          widget.registry ?? await ref.read(sourceRegistryProvider.future);
      _registry = registry;
      final description = await registry.descriptionFor(
        widget.instanceId,
        cancellation: _discovery,
      );
      _discovery.check();
      if (!description.capabilities.supports('search') ||
          description.search.targets.isEmpty) {
        throw PluginExecutionException(
          ht('hThisSourceDoesNotProvideSearch136'),
          code: 'unsupported',
        );
      }
      final instance = registry.store.find(widget.instanceId);
      if (!alreadyReady || _search == null) {
        _initSearchWith(registry, instance, description);
      } else {
        _search!.replaceProvider(SourceSearchProvider(instance, description));
      }
      if (mounted) setState(() {});
      if (widget.autoSubmit &&
          '${widget.parameters['query'] ?? ''}'.trim().isNotEmpty) {
        await _submit('${widget.parameters['query']}');
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      _starting = false;
    }
  }

  void _prepare(
    SourceSearchProvider provider,
    String object,
    String query, {
    bool initial = false,
  }) {
    final entry = initial ? widget.parameters['entry'] as String? : null;
    final selectedEntry = provider.description.searchEntry(
      object,
      entry ?? jsonMap(_state['entries'])[object],
    );
    var values = jsonMap(
      jsonMap(_state['profiles'])[_profile(object, selectedEntry)],
    );
    final controls = provider.description.capabilities.controls(
      'search',
      selectedEntry,
    );
    values = _registry!.gallery.restoreSortPreference(
      widget.instanceId,
      controls,
      values,
    );
    if (initial) {
      final parameters = {...widget.parameters}
        ..remove('query')
        ..remove('instance')
        ..remove('destination')
        ..remove('searchObject');
      values.addAll(jsonMap(parameters.remove('filters')));
      values.addAll(parameters);
      for (final field in controls.leaves) {
        final key = '${field['key']}';
        if (values[key] is String) {
          if (field['type'] == 'boolean' &&
              ['true', 'false'].contains(values[key])) {
            values[key] = values[key] == 'true';
          }
          if (field['type'] == 'number') {
            values[key] = num.tryParse(values[key]) ?? values[key];
          }
        }
      }
    }
    values.removeWhere(
      (key, _) =>
          const {'entry', 'cursor', 'instanceId', 'operation'}.contains(key),
    );
    _search!.prepare(
      query,
      object,
      provider,
      conditions: {
        ...values,
        if (selectedEntry != null) 'entry': selectedEntry,
      },
    );
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _accountChanged() {
    if (_account != _registry!.accountVersion(widget.instanceId)) {
      _account = _registry!.accountVersion(widget.instanceId);
      _search?.invalidate(
        widget.instanceId,
        PluginExecutionException(
          ht('hAccountChangedSearchAgain640'),
          code: 'auth_changed',
        ),
      );
      unawaited(_refreshDescription());
    }
    _changed();
  }

  Future<void> _refreshDescription() async {
    final account = _account;
    try {
      final description = await _registry!.descriptionFor(
        widget.instanceId,
        cancellation: _discovery,
      );
      if (!mounted || account != _account) return;
      _search?.replaceProvider(
        SourceSearchProvider(
          _registry!.store.find(widget.instanceId),
          description,
        ),
      );
      setState(() => _error = null);
    } catch (error) {
      if (mounted && account == _account) setState(() => _error = error);
    }
  }

  Future<void> _save({bool record = false}) async {
    try {
      final group = _group;
      final query = group.queryOverride ?? _search!.query;
      _state = {
        ..._state,
        'object': group.object,
        'query': query,
        'entries': {...jsonMap(_state['entries']), group.object: group.entry},
        'profiles': {
          ...jsonMap(_state['profiles']),
          _profile(group.object, group.entry): group.conditions,
        },
      };
      final state = {..._state};
      await _registry!.gallery.updateNavigation(
        widget.instanceId,
        (navigation) => {
          ...navigation,
          'sourceSearch': state,
          if (record && navigation['recordSearchHistory'] != false)
            'searchHistory': [
              query,
              ...List<String>.from(
                navigation['searchHistory'] as List? ?? [],
              ).where((v) => v != query),
            ].take(20).toList(),
        },
      );
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _sortChanged(Map<String, dynamic> values) async {
    final controls = _group.provider.description.capabilities.controls(
      'search',
      _group.entry,
    );
    try {
      await _registry!.gallery.rememberSortPreference(
        widget.instanceId,
        controls,
        values,
      );
    } catch (error) {
      if (mounted) {
        showWowToast(context, sourceError(error), tone: WowToastTone.error);
      }
    }
  }

  Future<void> _submit(String query) async {
    if (query.trim().isEmpty) return;
    if (query.contains('://') &&
        !_group.provider.description.search.acceptsUrlQuery(
          query,
          _group.object,
        )) {
      if (mounted) {
        showWowToast(context, ht('hSelectADirectItemWithASource390'));
      }
      return;
    }
    _search!.changeQuery(widget.instanceId, query);
    await _save(record: true);
  }

  void _object(String value, String query) {
    final previous = _group;
    final submitted = _search!.submitted;
    unawaited(_save());
    _prepare(previous.provider, value, query);
    unawaited(_save());
    if (submitted) unawaited(_submit(query));
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final heroTag = 'wow_source_search_${widget.instanceId}';
    return _error != null || _search == null
        ? SourceScaffold(
            instanceId: widget.instanceId,
            resolveDescription: false,
            showNavigation: false,
            title: ht('hSearch465'),
            titleWidget: Hero(
              tag: heroTag,
              flightShuttleBuilder: (_, _, _, _, toHeroContext) => Material(
                type: MaterialType.transparency,
                child: (toHeroContext.widget as Hero).child,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: IgnorePointer(
                  child: WowSearchBar(hintText: ht('hSearchLinkId466')),
                ),
              ),
            ),
            description: _registry?.cachedDescription(widget.instanceId),
            destination: widget.parameters['destination'] as String?,
            body: _error == null
                ? const Center(child: CircularProgressIndicator())
                : SourceFailure(
                    _error!,
                    retry: _search == null ? _start : _refreshDescription,
                  ),
          )
        : GlobalSearchResults(
            _registry!,
            _search!,
            _group,
            destination: widget.parameters['destination'] as String?,
            searchHeroTag: heroTag,
            key: ObjectKey(_group),
            onSubmit: _submit,
            onObjectChanged: _object,
            onConditionsChanged: (_) => unawaited(_save()),
            onSortChanged: (values) => unawaited(_sortChanged(values)),
            help: SearchHelpButton(
              changes: _search,
              rows: () => currentSearchCoverage(
                providers: [_group.provider],
                instances: _registry!.store.instances,
                object: _group.object,
                selected: {widget.instanceId},
                groups: _search!.groups,
                cachedDescription: _registry!.cachedDescription,
              ),
            ),
          );
  }

  @override
  void dispose() {
    _discovery.cancel();
    _registry?.gallery.removeListener(_accountChanged);
    _search?.removeListener(_changed);
    _search?.dispose();
    super.dispose();
  }
}
