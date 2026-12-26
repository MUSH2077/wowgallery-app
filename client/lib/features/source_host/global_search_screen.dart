import 'search_coverage.dart';
import 'search_help.dart';
import 'source_identity_icon.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_instance_directory.dart';
import '../../plugins/plugin_runtime.dart';
import '../../plugins/global_search_controller.dart';
import '../../plugins/host_search_store.dart';
import '../../shared/widgets/gallery_options_sheet.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import 'source_widgets.dart';
import 'source_branding.dart';
import 'gallery_catalog.dart';
import 'gallery_detail_link.dart';
import 'global_search_results.dart';
import 'saved_search_editor.dart';
import 'saved_search_library.dart';
import 'settings_template.dart';
import '../../plugins/saved_search.dart';
import '../../shared/widgets/host_action_theme.dart';
import 'work_selection_overlay.dart';
import '../../shared/widgets/wow_toast.dart';

class GlobalSearchScreen extends ConsumerStatefulWidget {
  const GlobalSearchScreen({
    this.initialInstance,
    this.initialQuery,
    this.autoSubmit = false,
    this.registry,
    super.key,
  });
  final String? initialInstance, initialQuery;
  final bool autoSubmit;
  final SourceRegistry? registry;
  @override
  ConsumerState<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends ConsumerState<GlobalSearchScreen>
    with WidgetsBindingObserver {
  final _text = TextEditingController(),
      _focus = FocusNode(),
      _scroll = ScrollController();
  final _providers = <SourceSearchProvider>[], _selected = <String>{};
  final _discovery = PluginCancellation();
  final _accounts = <String, int>{};
  SourceRegistry? _registry;
  GlobalSearchController? _search;
  HostSearchStore? _preferences;
  Object? _error;
  final _sourceErrors = <String, Object>{};
  String _object = 'works';
  String? _suggestionSource;
  Timer? _debounce;
  PluginCancellation? _suggestionRequest;
  int _suggestionGeneration = 0;
  List<Map<String, dynamic>> _suggestions = [];
  bool _ready = false, _showHidden = false;
  bool _editingScheme = false;
  bool _suggestionPanelOpen = false;
  SavedSearch? _runningScheme;
  final _schemeProblems = <String>[];

  String _schemeId() =>
      'search-${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 32)}';

  SavedSearch _snapshot() {
    final sources = <SavedSearchSource>[];
    for (final id in _selected) {
      final group = _search!.groups.where((g) => g.id == id).firstOrNull;
      final existing = _runningScheme?.sources
          .where((s) => s.instanceId == id)
          .firstOrNull;
      final provider = _providers.where((p) => p.instance.id == id).firstOrNull;
      if (group != null) {
        sources.add(
          SavedSearchSource.fromRuntime(
            instanceId: id,
            description: group.provider.description,
            object: group.object,
            queryOverride: group.queryOverride,
            conditions: group.savedConfiguration
                ? {...group.conditions, ...group.loadedConditions}
                : SavedSearchSource.editable(
                    group.provider.description,
                    group.object,
                    {...group.conditions, ...group.loadedConditions},
                  ),
          ),
        );
      } else if (existing != null) {
        sources.add(existing);
      } else if (provider != null) {
        sources.add(
          SavedSearchSource(
            instanceId: id,
            conditions: SavedSearchSource.editable(
              provider.description,
              _object,
              const {},
            ),
          ),
        );
      }
    }
    return SavedSearch(
      id: _schemeId(),
      name: '',
      query: _text.text.trim(),
      object: _object,
      sources: sources,
    );
  }

  Future<void> _editScheme(SavedSearch scheme, [bool copy = false]) async {
    _focus.unfocus();
    _editingScheme = true;
    _inputChanged();
    try {
      final edited = await Navigator.of(context).push<SavedSearch>(
        MaterialPageRoute(
          builder: (_) => SavedSearchEditor(
            scheme: copy
                ? scheme.copyWith(
                    id: _schemeId(),
                    name: '${scheme.name} · ${ht('hSavedSearchCopy')}',
                  )
                : scheme,
            providers: List.of(_providers),
          ),
        ),
      );
      if (edited != null && mounted) {
        await _save(_preferences!.saveScheme(edited));
      }
    } finally {
      _editingScheme = false;
    }
  }

  Future<void> _schemes() async {
    _focus.unfocus();
    final scheme = await Navigator.of(context).push<SavedSearch>(
      MaterialPageRoute(
        builder: (_) => SavedSearchLibrary(
          store: _preferences!,
          edit: _editScheme,
          remove: (s) async {
            final confirmed = await showWowConfirmDialog(
              context: context,
              title: ht('hDelete421', [s.name]),
              confirmLabel: ht('hDelete420'),
              destructive: true,
            );
            if (confirmed == true && mounted) {
              await _save(_preferences!.deleteScheme(s.id));
            }
          },
        ),
      ),
    );
    if (scheme != null && mounted) await _runScheme(scheme);
  }

  Future<void> _runScheme(SavedSearch scheme) async {
    _runningScheme = scheme;
    _schemeProblems.clear();
    _focus.unfocus();
    _text.text = scheme.query;
    _object = scheme.object;
    _selected
      ..clear()
      ..addAll(scheme.sources.map((s) => s.instanceId));
    final available = _providers
        .where(
          (p) =>
              _registry!.store.instances.any(
                (i) => i.id == p.instance.id && i.enabled,
              ) &&
              _registry!.packages.isEnabled(p.instance.pluginId),
        )
        .toList();
    for (final config in scheme.sources) {
      if (!available.any((p) => p.instance.id == config.instanceId)) {
        _schemeProblems.add(
          '${config.instanceId}: ${ht('hSavedSearchUnavailable')}',
        );
      }
    }
    _search!.prepareSaved(scheme, available);
    _search!.runPrepared();
    _setSuggestionSource();
    await _save(_preferences!.record(scheme.query, scheme.object));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _text.addListener(_inputChanged);
    _focus.addListener(_inputChanged);
    unawaited(_start());
  }

  void _message(Object error) {
    if (mounted) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }

  Future<void> _save(Future<void> write) async {
    try {
      await write;
    } catch (error) {
      _message(error);
    }
  }

  Future<void> _start() async {
    try {
      final SourceRegistry registry =
          widget.registry ?? (await ref.read(sourceRegistryProvider.future));
      if (!mounted) return;
      _registry = registry;
      final preferences = _preferences = registry.searchSettings;
      _search = GlobalSearchController((id, params, token) async {
        final group = _search!.groups.where((g) => g.id == id).firstOrNull;
        final saved = group?.savedConfiguration == true
            ? SavedSearchSource.fromRuntime(
                instanceId: id,
                description: group!.provider.description,
                object: group.object,
                conditions: {...group.conditions, ...group.loadedConditions},
              )
            : null;
        final description = await registry.descriptionFor(
          id,
          cancellation: token,
        );
        token.check();
        if (saved != null &&
            !saved.supports(description, '${params['searchObject']}')) {
          throw PluginExecutionException(
            ht('hSavedSearchNeedsAdjustment'),
            code: 'input',
          );
        }
        if (!description.capabilities.supports('search') ||
            !description.search.supports('${params['searchObject']}')) {
          throw PluginExecutionException(
            ht('hThisAccountDoesNotSupportThisSearch160'),
            code: 'permission',
          );
        }
        _search!.replaceProvider(
          SourceSearchProvider(registry.store.find(id), description),
        );
        final request = {...params}..remove('searchObject');
        request['inputMode'] = 'keyword';
        return registry.call(id, 'search', request, cancellation: token);
      }, previewContextFor: registry.browseSessionContext);
      _search!.addListener(_changed);
      preferences.addListener(_changed);
      final directory = await SourceInstanceDirectory.resolve(
        registry.store.instances,
        registry.packages.inspect,
      );
      _discovery.check();
      final available = directory.content
          .where((i) => i.enabled && registry.packages.isEnabled(i.pluginId))
          .toList();
      final results = <String, SourceSearchProvider>{};
      var next = 0;
      Future<void> worker() async {
        while (next < available.length && !_discovery.isCancelled) {
          final instance = available[next++];
          try {
            final description = await registry.specification(
              instance.id,
              cancellation: _discovery,
            );
            if (description.search.targets.isNotEmpty) {
              results[instance.id] = SourceSearchProvider(
                instance,
                description,
              );
            }
          } catch (error) {
            _sourceErrors[instance.id] = error;
          }
        }
      }

      await Future.wait(List.generate(3, (_) => worker()));
      if (!mounted) return;
      _providers.addAll([
        for (final instance in available)
          if (results[instance.id] != null) results[instance.id]!,
      ]);
      _object = widget.initialInstance == null ? preferences.object : 'works';
      _text.text = widget.initialQuery ?? preferences.query;
      if (widget.initialInstance != null) {
        _selected.add(widget.initialInstance!);
      } else if (preferences.selected != null) {
        _selected.addAll(preferences.selected!);
      } else {
        for (final provider in _providers) {
          final spec = provider.description;
          final instance = provider.instance;
          if (!spec.search.defaultSelected ||
              !spec.search.requiredConfig.every(
                (key) => '${instance.config[key] ?? ''}'.trim().isNotEmpty,
              )) {
            continue;
          }
          final scope = registry.browseSessionContext(instance.id);
          final package = await registry.packages.inspect(instance.pluginId);
          _discovery.check();
          if (package?.manifest.category != 'online') continue;
          final required = spec.auth.data['requiredFields'];
          if (required is List && required.isNotEmpty) {
            final account = await registry.accountSummary(
              instance.id,
              spec,
              cancellation: _discovery,
            );
            if (!account.configured) continue;
          }
          if (scope == registry.browseSessionContext(instance.id)) {
            _selected.add(instance.id);
          }
        }
        _discovery.check();
        await preferences.choose(_selected.toList());
      }
      if (!mounted || _discovery.isCancelled) return;
      _accounts.addAll({
        for (final p in _providers)
          p.instance.id: registry.accountVersion(p.instance.id),
      });
      registry.gallery.addListener(_accountChanged);
      _setSuggestionSource();
      setState(() => _ready = true);
      if (widget.autoSubmit && widget.initialQuery?.isNotEmpty == true) {
        await _submit();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _accountChanged() {
    if (_registry == null) return;
    for (final p in _providers) {
      final version = _registry!.accountVersion(p.instance.id);
      if (_accounts[p.instance.id] != version) {
        _accounts[p.instance.id] = version;
        _search?.invalidate(
          p.instance.id,
          PluginExecutionException(
            ht('hAccountChangedSearchAgainUsingTheCurrent638'),
            code: 'auth_changed',
          ),
        );
      }
    }
    _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAvailability();
  }

  void _checkAvailability() {
    final registry = _registry;
    if (registry == null) return;
    _accountChanged();
    for (final p in _providers) {
      final instance = registry.store.instances
          .where((i) => i.id == p.instance.id)
          .firstOrNull;
      if (instance == null ||
          !instance.enabled ||
          !registry.packages.isEnabled(p.instance.pluginId)) {
        _search?.invalidate(
          p.instance.id,
          PluginExecutionException(
            ht('hSourceDisabledConfigurationRetained312'),
            code: 'disabled',
          ),
        );
      }
    }
  }

  List<SourceSearchProvider> get _chosen =>
      _providers.where((p) => _selected.contains(p.instance.id)).toList();
  List<SourceSearchProvider> get _suggestionProviders => _chosen
      .where(
        (p) =>
            p.description.search.suggestions &&
            p.description.capabilities.supports('searchSuggestions'),
      )
      .toList();

  void _setSuggestionSource() {
    final sources = _suggestionProviders;
    if (!sources.any((p) => p.instance.id == _suggestionSource)) {
      _suggestionSource = sources.firstOrNull?.instance.id;
    }
  }

  void _selectSuggestionSource(String id) {
    if (_suggestionSource == id) return;
    setState(() {
      _suggestionSource = id;
      _suggestionPanelOpen = true;
    });
    _requestSuggestionsNow();
    if (!_focus.hasFocus) {
      _focus.requestFocus();
    }
  }

  void _inputChanged() {
    if (_focus.hasFocus && !_editingScheme) {
      _suggestionPanelOpen = true;
    }
    _requestSuggestionsNow();
  }

  void _requestSuggestionsNow() {
    _debounce?.cancel();
    _suggestionRequest?.cancel();
    final generation = ++_suggestionGeneration;
    _suggestions = [];
    if (mounted) setState(() {});
    final text = _text.text.trim();
    if (!_suggestionPanelOpen ||
        _editingScheme ||
        _suggestionSource == null ||
        text.isEmpty ||
        text.contains('://')) {
      return;
    }
    final word = text.split(RegExp(r'\s+')).last;
    _debounce = Timer(const Duration(milliseconds: 280), () async {
      final token = _suggestionRequest = PluginCancellation();
      try {
        final value = await _registry!.call(
          _suggestionSource!,
          'searchSuggestions',
          {'query': word},
          cancellation: token,
        );
        if (mounted && generation == _suggestionGeneration) {
          setState(
            () => _suggestions = jsonMaps(value['tags']).take(12).toList(),
          );
        }
      } catch (error) {
        if (mounted && generation == _suggestionGeneration) _message(error);
      }
    });
  }

  void _insert(String tag) {
    final text = _text.text;
    _text.value = TextEditingValue(
      text: text.replaceFirst(RegExp(r'\S*\s*$'), tag),
      selection: TextSelection.collapsed(
        offset: text.replaceFirst(RegExp(r'\S*\s*$'), tag).length,
      ),
    );
  }

  List<(SourceSearchProvider, SourceDirectInput)> get _direct => [
    for (final provider in _providers)
      for (final input in provider.description.search.recognize(_text.text))
        (provider, input),
  ];
  Future<void> _submit() async {
    if (!_ready || _text.text.trim().isEmpty) return;
    if (_text.text.contains('://')) {
      _message(
        PluginExecutionException(
          ht('hSelectADirectItemWithASource391'),
          code: 'input',
        ),
      );
      return;
    }
    _focus.unfocus();
    _suggestionPanelOpen = false;
    if (_runningScheme != null) {
      final current = _runningScheme!;
      final snapshot = _snapshot();
      await _runScheme(
        SavedSearch(
          id: current.id,
          name: current.name,
          query: _text.text.trim(),
          object: _object,
          sources: snapshot.sources,
        ),
      );
      return;
    }
    _checkAvailability();
    _search!.submit(_text.text, _object, _chosen);
    await _save(_preferences!.record(_text.text.trim(), _object));
  }

  Future<void> _toggle(String id, bool value) async {
    setState(() {
      if (value) {
        _selected.add(id);
      } else {
        _selected.remove(id);
      }
      _setSuggestionSource();
    });
    _inputChanged();
    if (_runningScheme != null) {
      final submitted = _search!.submitted;
      final snapshot = _snapshot();
      _runningScheme = snapshot;
      _search!.prepareSaved(snapshot, _chosen);
      if (submitted) _search!.runPrepared();
    } else {
      _search!.select(_chosen);
    }
    if (widget.initialInstance == null) {
      await _save(_preferences!.choose(_selected.toList()));
    }
  }

  Future<void> _target(String object) async {
    setState(() => _object = object);
    // Switching the object is an explicit search action only for an already submitted session.
    if (_runningScheme != null) {
      final submitted = _search!.submitted;
      final snapshot = _snapshot();
      _runningScheme = snapshot;
      _search!.prepareSaved(snapshot, _chosen);
      if (submitted) _search!.runPrepared();
    } else {
      _search!.submit(
        _search!.submitted ? _search!.query : '',
        object,
        _chosen,
      );
    }
    if (widget.initialInstance == null) {
      await _save(_preferences!.set('object', object));
    }
  }

  Future<void> _retry(SearchGroup group) async {
    _search!.retry(group.id);
  }

  void _complete(SearchGroup group) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GlobalSearchResults(_registry!, _search!, group),
    ),
  );
  Widget _targets() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: WowDesignTokens.space12),
    child: Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  avatar: const Icon(Icons.image_outlined, size: 16),
                  label: Text(ht('hWork686')),
                  selected: _object == 'works',
                  onSelected: (_) => _target('works'),
                ),
                const SizedBox(width: WowDesignTokens.space8),
                ChoiceChip(
                  avatar: const Icon(Icons.person_outline, size: 16),
                  label: Text(ht('hCreator695')),
                  selected: _object == 'creators',
                  onSelected: (_) => _target('creators'),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: ht('hSavedSearchSave'),
          icon: const HostActionIcon(null, Icons.bookmark_add_outlined),
          onPressed: () => _editScheme(_snapshot()),
        ),
        SearchHelpButton(
          changes: _search,
          rows: () => currentSearchCoverage(
            providers: _providers,
            instances: _registry!.store.instances,
            object: _object,
            selected: _selected,
            groups: _search!.groups,
            discoveryErrors: _sourceErrors,
            cachedDescription: _registry!.cachedDescription,
          ),
        ),
      ],
    ),
  );

  Future<void> _openSourcesPicker() async {
    await showWowFormSheet<void>(
      context: context,
      builder: (sheetContext) => ListenableBuilder(
        listenable: Listenable.merge([_search!, _preferences!]),
        builder: (context, _) => WowFormSheet(
          title: ht('hGlobalSearch405'),
          maxHeightFraction: 0.78,
          body: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              WowDesignTokens.space16,
              WowDesignTokens.space4,
              WowDesignTokens.space16,
              WowDesignTokens.space16,
            ),
            child: _sources(),
          ),
        ),
      ),
    );
  }

  Widget _sourceChipStrip() {
    if (_providers.isEmpty && _sourceErrors.isEmpty) {
      return const SizedBox.shrink();
    }
    final tokens = WowDesignTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space4),
      child: SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(
            horizontal: WowDesignTokens.space12,
          ),
          children: [
            for (final provider in _providers) ...[
              FilterChip(
                avatar: SourceIdentityIcon(provider.instance.id, size: 18),
                label: Text(provider.instance.name),
                selected: _selected.contains(provider.instance.id),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (value) => _toggle(provider.instance.id, value),
              ),
              const SizedBox(width: WowDesignTokens.space8),
            ],
            ActionChip(
              avatar: Icon(
                _sourceErrors.isNotEmpty
                    ? Icons.warning_amber_rounded
                    : Icons.tune_rounded,
                size: 16,
                color: _sourceErrors.isNotEmpty ? tokens.warning : tokens.muted,
              ),
              label: Text(
                '${_selected.length}/${_providers.length}',
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onPressed: _openSourcesPicker,
            ),
          ],
        ),
      ),
    );
  }

  Widget _sources() => WowSurfaceCard(
    padding: EdgeInsets.zero,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < _providers.length; i++) ...[
          if (i > 0) const Divider(height: 0.5, indent: 56),
          CheckboxListTile(
            value: _selected.contains(_providers[i].instance.id),
            secondary: SourceIdentityIcon(_providers[i].instance.id),
            title: Text(_providers[i].instance.name),
            subtitle: Text(
              '${_providers[i].description.search.scope}${_providers[i].description.search.supports(_object) ? '' : ht('rExtraCreatorSearchUnsupported0')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onChanged: (value) =>
                _toggle(_providers[i].instance.id, value == true),
          ),
        ],
        for (final entry in _sourceErrors.entries) ...[
          if (_providers.isNotEmpty) const Divider(height: 0.5, indent: 16),
          ListTile(
            title: Text(_registry!.store.find(entry.key).name),
            subtitle: Text(sourceError(entry.value)),
            trailing: IconButton(
              tooltip: ht('hSourceSettings310'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () =>
                  context.push('${sourcePath(entry.key)}/settings'),
            ),
          ),
        ],
      ],
    ),
  );
  Widget _options() => GalleryOptionsButton(
    filterBuilder: (context, refresh) => ListenableBuilder(
      listenable: Listenable.merge([_search!, _preferences!]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sources(),
          const SizedBox(height: WowDesignTokens.space12),
          SettingsGroup(
            ht('hRecordSearchHistory259'),
            children: [
              SwitchListTile(
                title: Text(ht('hRecordSearchHistory259')),
                value: _preferences!.recordHistory,
                onChanged: (v) => _save(_preferences!.set('recordHistory', v)),
              ),
              if (_preferences!.history.isNotEmpty)
                ListTile(
                  leading: Icon(
                    Icons.delete_sweep_outlined,
                    color: WowDesignTokens.of(context).danger,
                  ),
                  title: Text(
                    ht('hClearSearchHistory384'),
                    style: TextStyle(color: WowDesignTokens.of(context).danger),
                  ),
                  trailing: WowStatusBadge(
                    label: '${_preferences!.history.length}',
                    color: WowDesignTokens.of(context).muted,
                  ),
                  onTap: () => _save(_preferences!.delete(null)),
                ),
            ],
          ),
        ],
      ),
    ),
    sortBuilder: (context, refresh) => GalleryOptionChoice(
      title: ht('hOrderOfSourceGroups306'),
      value: _preferences!.order,
      options: {
        'sources': ht('hOrderInSourceCenter313'),
        'name': ht('hSourceName309'),
      },
      onChanged: (value) {
        _save(_preferences!.set('order', value));
        refresh();
      },
    ),
    displayBuilder: (context, refresh) => ListenableBuilder(
      listenable: _preferences!,
      builder: (context, _) => Column(
        children: [
          SwitchListTile(
            title: Text(ht('hShowPreviewInformation541')),
            value: _preferences!.showInformation,
            onChanged: (v) => _save(_preferences!.set('showInformation', v)),
          ),
          SwitchListTile(
            title: Text(ht('hShowEmptyGroups538')),
            value: _preferences!.showEmpty,
            onChanged: (v) => _save(_preferences!.set('showEmpty', v)),
          ),
          ListTile(
            subtitle: Text(
              ht('hAdjustCompactPreviewsHereCompleteResultsUse645'),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final tokens = WowDesignTokens.of(context);
    final suggestionProviders = _suggestionProviders;
    final activeSuggestionSource =
        suggestionProviders.any((p) => p.instance.id == _suggestionSource)
        ? _suggestionSource
        : suggestionProviders.firstOrNull?.instance.id;
    final hasFocusedSuggestions =
        (_focus.hasFocus || _suggestionPanelOpen) &&
        !_editingScheme &&
        (activeSuggestionSource != null ||
            _suggestions.isNotEmpty ||
            (_chosen.length == 1 &&
                _chosen.single.description.searchHints.isNotEmpty));
    return SourceScaffold(
      title: ht('hGlobalSearch405'),
      titleWidget: Hero(
        tag: kGlobalSearchHeroTag,
        flightShuttleBuilder: (_, _, _, _, toHeroContext) => Material(
          type: MaterialType.transparency,
          child: toHeroContext.widget,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: WowSearchBar(
            hintText: ht('hSearchLinkId466'),
            controller: _text,
            focusNode: _focus,
            autofocus:
                !widget.autoSubmit && (widget.initialQuery?.isEmpty ?? true),
            showSubmitButton: true,
            onSubmitted: _submit,
          ),
        ),
      ),
      showNavigation: false,
      actions: [
        IconButton(
          tooltip: ht('hImageSearchTitle'),
          icon: const Icon(Icons.image_search_rounded),
          onPressed: () => context.push('/image-search'),
        ),
        if (_ready) ...[
          IconButton(
            tooltip: ht('hSavedSearchLibrary'),
            icon: const HostActionIcon(null, Icons.bookmarks_outlined),
            onPressed: _schemes,
          ),
          _options(),
        ],
      ],
      body: _error != null
          ? SourceFailure(_error!)
          : !_ready
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_preferences!.recoveredPreferences)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: WowSurfaceCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 18,
                            color: tokens.muted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ht('hSearchPreferencesRecovered'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 0, 4),
                  child: _targets(),
                ),
                _sourceChipStrip(),
                Expanded(
                  child: WorkSelectionHost(
                    registry: _registry!,
                    scopeKey:
                        'global-search|${_search!.query}|${_search!.object}',
                    scrollController: _scroll,
                    allLoadedWorks: _allVisibleSearchWorks,
                    child: ListView(
                      controller: _scroll,
                      key: const PageStorageKey('global-search'),
                      padding: wowScrollPadding(
                        context,
                        const EdgeInsets.fromLTRB(12, 4, 12, 16),
                      ),
                      children: [
                        for (final problem in _schemeProblems)
                          WowSurfaceCard(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Text(problem),
                          ),
                        if (_direct.isNotEmpty) ...[
                          WowSurfaceCard(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    4,
                                    12,
                                    4,
                                  ),
                                  child: Text(
                                    ht('hOpenCorrespondingSource653'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(color: tokens.muted),
                                  ),
                                ),
                                for (final candidate in _direct)
                                  ListTile(
                                    dense: true,
                                    leading: SourceIdentityIcon(
                                      candidate.$1.instance.id,
                                    ),
                                    title: Text(
                                      '${candidate.$1.instance.name} · ${candidate.$2.type == 'work' ? ht('hWork686') : ht('hCreator695')} ${candidate.$2.id}',
                                    ),
                                    trailing: const Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                    ),
                                    onTap: () {
                                      _focus.unfocus();
                                      context.push(
                                        candidate.$2.type == 'work'
                                            ? workPath(
                                                WorkRef(
                                                  candidate.$1.instance.id,
                                                  candidate.$2.id,
                                                ),
                                              )
                                            : creatorPath(
                                                candidate.$1.instance.id,
                                                candidate.$2.id,
                                              ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (hasFocusedSuggestions)
                          WowSurfaceCard(
                            key: const ValueKey(
                              'global_search_suggestion_card',
                            ),
                            margin: const EdgeInsets.only(bottom: 12),
                            child: Focus(
                              canRequestFocus: false,
                              descendantsAreFocusable: false,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (suggestionProviders.length >= 2) ...[
                                    Row(
                                      children: [
                                        Text(
                                          ht('hSuggestionSource321'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(color: tokens.muted),
                                        ),
                                        const Spacer(),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 16,
                                          tooltip: ht('hCloseViewer223'),
                                          icon: const Icon(Icons.close_rounded),
                                          onPressed: () => setState(() {
                                            _suggestionPanelOpen = false;
                                            _focus.unfocus();
                                          }),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          for (final p
                                              in suggestionProviders) ...[
                                            ChoiceChip(
                                              key: ValueKey(
                                                'suggestion-source-chip-${p.instance.id}',
                                              ),
                                              avatar: SourceIdentityIcon(
                                                p.instance.id,
                                                size: 16,
                                              ),
                                              label: Text(p.instance.name),
                                              selected:
                                                  p.instance.id ==
                                                  activeSuggestionSource,
                                              showCheckmark: false,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onSelected: (_) =>
                                                  _selectSuggestionSource(
                                                    p.instance.id,
                                                  ),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ] else if (suggestionProviders.length ==
                                      1) ...[
                                    Row(
                                      children: [
                                        SourceIdentityIcon(
                                          suggestionProviders
                                              .single
                                              .instance
                                              .id,
                                          size: 16,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            '${ht('hSuggestionSource321')} · ${suggestionProviders.single.instance.name}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelMedium
                                                ?.copyWith(color: tokens.muted),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          iconSize: 16,
                                          tooltip: ht('hCloseViewer223'),
                                          icon: const Icon(Icons.close_rounded),
                                          onPressed: () => setState(() {
                                            _suggestionPanelOpen = false;
                                            _focus.unfocus();
                                          }),
                                        ),
                                      ],
                                    ),
                                  ],
                                  for (final tag in _suggestions)
                                    ListTile(
                                      dense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                      title: Text('${tag['name']}'),
                                      subtitle: tag['translatedName'] == null
                                          ? null
                                          : Text('${tag['translatedName']}'),
                                      onTap: () => _insert(
                                        '${tag['value'] ?? tag['name']}',
                                      ),
                                    ),
                                  if (activeSuggestionSource != null &&
                                      _chosen.any(
                                        (p) =>
                                            p.instance.id ==
                                                activeSuggestionSource &&
                                            p.description.capabilities.supports(
                                              'trendingTags',
                                            ),
                                      ))
                                    TextButton.icon(
                                      icon: const Icon(
                                        Icons.local_fire_department_outlined,
                                        size: 18,
                                      ),
                                      onPressed: () async {
                                        _debounce?.cancel();
                                        _suggestionRequest?.cancel();
                                        final generation =
                                            ++_suggestionGeneration;
                                        final token = _suggestionRequest =
                                            PluginCancellation();
                                        try {
                                          final tags = await _registry!.call(
                                            activeSuggestionSource,
                                            'trendingTags',
                                            {},
                                            cancellation: token,
                                          );
                                          if (mounted &&
                                              generation ==
                                                  _suggestionGeneration) {
                                            setState(
                                              () => _suggestions = jsonMaps(
                                                tags['tags'],
                                              ),
                                            );
                                          }
                                        } catch (error) {
                                          if (generation ==
                                              _suggestionGeneration) {
                                            _message(error);
                                          }
                                        }
                                      },
                                      label: Text(ht('hPopularTags417')),
                                    ),
                                  if (_chosen.length == 1 &&
                                      _chosen
                                          .single
                                          .description
                                          .searchHints
                                          .isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          for (final hint
                                              in _chosen
                                                  .single
                                                  .description
                                                  .searchHints)
                                            ActionChip(
                                              label: Text('${hint['label']}'),
                                              onPressed: () => _text.text =
                                                  '${_text.text.trim()} ${hint['suffix']}',
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        if (!_search!.submitted) ...[
                          if (_preferences!.history.isNotEmpty)
                            SettingsGroup(
                              ht('hRecordSearchHistory259'),
                              trailing: TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () =>
                                    _save(_preferences!.delete(null)),
                                child: Text(ht('hClearSearchHistory384')),
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(
                                    WowDesignTokens.space12,
                                  ),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      for (final term in _preferences!.history)
                                        InputChip(
                                          label: Text(term),
                                          onPressed: () => _text.text = term,
                                          onDeleted: () =>
                                              _save(_preferences!.delete(term)),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          if (_preferences!.schemes.isNotEmpty)
                            SettingsGroup(
                              ht('hSavedSearchLibrary'),
                              trailing: TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: _schemes,
                                child: Text(ht('hViewMore107')),
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(
                                    WowDesignTokens.space12,
                                  ),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      for (final scheme
                                          in _preferences!.schemes.take(6))
                                        ActionChip(
                                          avatar: const Icon(
                                            Icons.play_arrow_rounded,
                                            size: 16,
                                          ),
                                          label: Text(scheme.name),
                                          onPressed: () => _runScheme(scheme),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          if (_chosen.length == 1 &&
                              (_chosen
                                              .single
                                              .instance
                                              .navigation['searchHistory']
                                          as List? ??
                                      [])
                                  .isNotEmpty)
                            SettingsGroup(
                              ht('hLegacyHistoryForThisSource131'),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(
                                    WowDesignTokens.space12,
                                  ),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      for (final term
                                          in _chosen
                                                  .single
                                                  .instance
                                                  .navigation['searchHistory']
                                              as List)
                                        ActionChip(
                                          label: Text('$term'),
                                          onPressed: () => _text.text = '$term',
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          if (_preferences!.history.isEmpty &&
                              _preferences!.schemes.isEmpty)
                            WowEmptyState(
                              icon: Icons.travel_explore_outlined,
                              title: ht('hEnterKeywordsAndSearch460'),
                              subtitle: ht(
                                'hYouCanAdjustThisSourceSFilters297',
                              ),
                            ),
                        ] else
                          ..._results(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  List<SourceWork> _allVisibleSearchWorks() {
    if (_registry == null || _search == null) return const [];
    final all = <SourceWork>[];
    for (final group in _search!.groups) {
      final page = group.page;
      if (page == null) continue;
      final controls = group.provider.description.capabilities.controls(
        'search',
        group.entry,
      );
      final values = {
        ...group.parameters(_search!.query),
        ...group.loadedConditions,
      };
      final works = controls
          .applyLoaded(page.works.map((w) => w.data).toList(), values)
          .map((data) => SourceWork.fromJson(group.id, data))
          .where((w) => !_registry!.hidden(w))
          .take(12);
      for (final work in works) {
        all.add(_registry!.gallery.present(work));
      }
    }
    return all;
  }

  List<Widget> _results() {
    final groups = [..._search!.groups];
    if (_preferences!.order == 'name') {
      groups.sort(
        (a, b) => a.provider.instance.name.compareTo(b.provider.instance.name),
      );
    }
    final hidden = groups
        .where(
          (g) => g.status == SearchGroupStatus.empty && g.page?.cursor == null,
        )
        .length;
    final tokens = WowDesignTokens.of(context);
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    ht('hCompletedSources590', [
                      _search!.completed,
                      groups.length,
                    ]),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.muted,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (!_preferences!.showEmpty && hidden > 0)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => setState(() => _showHidden = !_showHidden),
                    child: Text(
                      ht('hEmptyGroups10', [
                        _showHidden ? ht('rCollapse450') : ht('rView90'),
                        hidden,
                      ]),
                    ),
                  ),
              ],
            ),
            if (groups.isNotEmpty) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
                child: LinearProgressIndicator(
                  minHeight: 4,
                  value: _search!.completed / groups.length,
                ),
              ),
            ],
          ],
        ),
      ),
      if (groups.isEmpty)
        WowEmptyState(
          icon: Icons.travel_explore_outlined,
          title: ht('hNoSourcesParticipateInThisSearch335'),
          subtitle: ht('hAddSourcesInFiltersCreatorSearchRequires615'),
        ),
      for (final group in groups)
        if (_preferences!.showEmpty ||
            _showHidden ||
            group.status != SearchGroupStatus.empty ||
            group.page?.cursor != null)
          _group(group),
    ];
  }

  Widget _group(SearchGroup group) {
    final page = group.page;
    final controls = group.provider.description.capabilities.controls(
      'search',
      group.entry,
    );
    final values = {
      ...group.parameters(_search!.query),
      ...group.loadedConditions,
    };
    final works = controls
        .applyLoaded(page?.works.map((w) => w.data).toList() ?? [], values)
        .map((data) => SourceWork.fromJson(group.id, data))
        .where((w) => !_registry!.hidden(w))
        .take(12)
        .toList();
    final creators = controls
        .applyLoaded(page?.creators ?? [], values)
        .where((c) => !_registry!.gallery.creatorHidden(group.id, '${c['id']}'))
        .take(12)
        .toList();
    final status = switch (group.status) {
      SearchGroupStatus.idle => ht('hReadyToSearch151'),
      SearchGroupStatus.queued => ht('hQueued360'),
      SearchGroupStatus.loading => ht('hLoading270'),
      SearchGroupStatus.success => ht('hInitialResults459'),
      SearchGroupStatus.empty => ht('hNoMatchesInThisBatch158'),
      SearchGroupStatus.failed => ht('hSearchFailed473'),
      SearchGroupStatus.permission => ht('hPermissionsOrAccountUnavailable413'),
    };
    final tokens = WowDesignTokens.of(context);
    final statusColor = switch (group.status) {
      SearchGroupStatus.success => tokens.success,
      SearchGroupStatus.failed || SearchGroupStatus.permission => tokens.danger,
      SearchGroupStatus.loading => tokens.accent,
      _ => tokens.muted,
    };
    return WowSurfaceCard(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SourceIdentityIcon(group.id),
              const SizedBox(width: 8),
              Expanded(
                child: SourceBrandHeading(
                  group.id,
                  group.provider.instance.name,
                ),
              ),
              WowStatusBadge(label: status, color: statusColor),
              if (page != null) ...[
                const SizedBox(width: 4),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _complete(group),
                  child: Text(ht('hViewMore107')),
                ),
              ],
            ],
          ),
          if (group.queryOverride != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                ht('hQueryForThisSource130', [group.queryOverride]),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          if (group.error != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(sourceError(group.error!)),
              trailing: TextButton(
                onPressed: () => _retry(group),
                child: Text(ht('hRetry659')),
              ),
            ),
          if (page?.warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                page!.warning!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.warning),
              ),
            ),
          if (works.isNotEmpty || creators.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: creators.isNotEmpty
                  ? math.max(
                      180,
                      104 +
                          GalleryWorkCard.lineHeight(
                                context,
                                Theme.of(context).textTheme.bodyMedium,
                              ) *
                              (_preferences!.showInformation ? 3 : 2),
                    )
                  : 176 +
                        (_preferences!.showInformation
                            ? GalleryWorkCard.lineHeight(
                                    context,
                                    Theme.of(context).textTheme.labelMedium,
                                  ) +
                                  GalleryWorkCard.lineHeight(
                                    context,
                                    Theme.of(context).textTheme.labelSmall,
                                  ) +
                                  18
                            : 0),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: works.isNotEmpty ? works.length : creators.length,
                separatorBuilder: (_, index) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  if (works.isEmpty) {
                    final creator = creators[index];
                    return SizedBox(
                      width: 220,
                      child: _creatorPreview(group.id, creator),
                    );
                  }
                  final work = _registry!.gallery.present(works[index]);
                  final cleanTitle = work.title.trim();
                  final creatorName =
                      '${work.creator['name'] ?? work.creator['displayName'] ?? ''}'
                          .trim();
                  return GalleryDetailLink(
                    siblings: () => works,
                    selectable: true,
                    registry: _registry!,
                    work: work,
                    media: GalleryCatalogPreview(_registry!, work),
                    builder: (media, open) {
                      final selection = WorkSelectionScope.readOf(context);
                      return SizedBox(
                        width: 156,
                        child: Material(
                          color: tokens.subtle,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              WowDesignTokens.cardRadius,
                            ),
                            side: BorderSide(
                              color: tokens.border.withValues(alpha: 0.5),
                              width: 0.5,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              if (selection != null &&
                                  selection.showSelectionBar) {
                                selection.toggle(work);
                                return;
                              }
                              open();
                            },
                            enableFeedback: false,
                            onLongPress: selection == null
                                ? null
                                : () => selection.startDragSelect(work),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(height: 168, width: 156, child: media),
                                if (_preferences!.showInformation &&
                                    (cleanTitle.isNotEmpty ||
                                        creatorName.isNotEmpty))
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      6,
                                      8,
                                      6,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (cleanTitle.isNotEmpty)
                                          Text(
                                            cleanTitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        if (creatorName.isNotEmpty)
                                          Text(
                                            creatorName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(color: tokens.muted),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
          if (page != null &&
              works.isEmpty &&
              creators.isEmpty &&
              (page.collections.isNotEmpty || page.records.isNotEmpty))
            for (final record in [...page.collections, ...page.records].take(3))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  '${record['name'] ?? record['title'] ?? record['id']}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => _complete(group),
              ),
          if (page?.cursor != null && page!.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: FilledButton.tonal(
                onPressed: () => _complete(group),
                child: Text(ht('hKeepLooking262')),
              ),
            ),
        ],
      ),
    );
  }

  Widget _creatorPreview(
    String id,
    Map<String, dynamic> creator,
  ) => WowSurfaceCard(
    padding: const EdgeInsets.all(10),
    onTap: () => context.push(
      creatorPath(id, '${creator['lookupKey'] ?? creator['id']}'),
    ),
    child: Column(
      children: [
        SizedBox.square(
          dimension: 68,
          child: ClipOval(
            child:
                creator['avatarUrl'] == null &&
                    creator['avatarResource'] == null
                ? const CircleAvatar(child: Icon(Icons.person_outline))
                : SourceImage(
                    registry: _registry!,
                    ref: AssetRef(
                      CreatorRef(id, '${creator['id']}'),
                      'avatar',
                      quality: 'thumbnail',
                    ),
                    asset: {
                      'thumbnailUrl': creator['avatarUrl'],
                      'thumbnailResource': creator['avatarResource'],
                    },
                    fit: BoxFit.cover,
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${creator['displayName'] ?? creator['name'] ?? creator['id']}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (_preferences!.showInformation && creator['totalWorks'] != null)
          Text(
            '${HostStrings.value(creator['totalWorks'])}${creator['totalWorks'] == null ? '' : ht('rExtraWorks3')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: WowDesignTokens.of(context).muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discovery.cancel();
    _debounce?.cancel();
    _suggestionRequest?.cancel();
    _registry?.gallery.removeListener(_accountChanged);
    _search?.removeListener(_changed);
    _search?.dispose();
    _preferences?.removeListener(_changed);
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }
}
