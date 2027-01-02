import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../core/preferences.dart';
import '../../plugins/source_bottom_bar_policy.dart';
import '../../plugins/source_registry.dart';
import 'host_action_theme.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import 'creator_library_screen.dart';
import 'host_home.dart';
import 'host_settings.dart';
import 'local_favorites_screen.dart';
import 'primary_navigation.dart';
import 'source_bottom_bar_resolver.dart';
import 'source_browser.dart';
import 'source_download_screen.dart';
import 'source_local_screen.dart';
import 'source_settings.dart';
import 'source_widgets.dart';

const hostPrimaryPaths = [
  '/',
  '/library',
  '/creator-library',
  '/downloads',
  '/settings',
];

bool _doubleBackToExitEnabled(WidgetRef ref) {
  try {
    return ref.watch(
      localPreferencesProvider.select((prefs) => prefs.doubleBackToExit),
    );
  } catch (_) {
    return false;
  }
}

class HostPrimaryPages extends ConsumerStatefulWidget {
  const HostPrimaryPages({
    required this.path,
    required this.parameters,
    super.key,
  });
  final String path;
  final Map<String, String> parameters;
  @override
  ConsumerState<HostPrimaryPages> createState() => _HostPrimaryPagesState();
}

class _HostPrimaryPagesState extends ConsumerState<HostPrimaryPages> {
  late bool _starred = widget.parameters['starred'] == 'true';

  @override
  void didUpdateWidget(HostPrimaryPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.path == '/library' && widget.parameters.containsKey('starred')) {
      _starred = widget.parameters['starred'] == 'true';
    }
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final shell = PrimaryNavigationShell(
      selected: widget.path,
      showSourceSwitch: true,
      onSelected: (path) => context.go(path),
      floatingNav: WowNavigationBar.isFloatingEnabled(ref),
      doubleBackToExit: _doubleBackToExitEnabled(ref),
      destinations: [
        PrimaryDestination(
          id: '/',
          contentIdentity: '/',
          label: ht('hHostHome'),
          icon: hostPrimaryIcon(0),
          builder: (_) => const HostHome(),
        ),
        PrimaryDestination(
          id: '/library',
          contentIdentity: _starred,
          label: ht('hLibrary491'),
          icon: hostPrimaryIcon(1),
          builder: (_) => LocalFavoritesScreen(
            key: ValueKey(_starred),
            initialStarredOnly: _starred,
          ),
        ),
        PrimaryDestination(
          id: '/creator-library',
          contentIdentity: '/creator-library',
          label: ht('hCreator124'),
          icon: hostPrimaryIcon(2),
          indicator: widget.path == '/creator-library'
              ? null
              : const CreatorMappingIndicator(),
          builder: (_) => const CreatorLibraryScreen(),
        ),
        PrimaryDestination(
          id: '/downloads',
          contentIdentity: '/downloads',
          label: ht('hDownload526'),
          icon: hostPrimaryIcon(3),
          builder: (_) => const SourceDownloadScreen(),
        ),
        PrimaryDestination(
          id: '/settings',
          contentIdentity: '/settings',
          label: ht('hSettings433'),
          icon: hostPrimaryIcon(4),
          builder: (_) => const HostSettings(),
        ),
      ],
    );
    // A pushed source detail animates its brand in MaterialApp. Keep this
    // retained route on its own palette, including real host theme changes.
    final host = context.dependOnInheritedWidgetOfExactType<HostTheme>();
    return host == null ? shell : AnimatedTheme(data: host.data, child: shell);
  }
}

class SourcePrimaryPages extends ConsumerStatefulWidget {
  const SourcePrimaryPages({
    required this.instanceId,
    required this.parameters,
    this.section,
    super.key,
  });
  final String instanceId;
  final String? section;
  final Map<String, String> parameters;
  @override
  ConsumerState<SourcePrimaryPages> createState() => _SourcePrimaryPagesState();
}

class _SourcePrimaryPagesState extends ConsumerState<SourcePrimaryPages> {
  SourceDescription? _description;
  SourceRegistry? _registry;
  String? _preparedContext;
  String _selected = 'sec:browse';
  Object? _error;
  int _generation = 0;
  final _parameters = <String, Map<String, String>>{};
  // Keep the same loading animation while ownership moves from declaration
  // discovery to the browser and finally to its first page.
  final _entryProgress = <String, GlobalKey>{};
  String? _settingsContext;
  Widget? _settingsPage;
  late final bool _defaultEntry =
      widget.section == null && widget.parameters.isEmpty;
  String? _initialTabId;
  int _seenPolicyRevision = -1;

  @override
  void initState() {
    super.initState();
    _registry = ref.read(sourceRegistryProvider).asData?.value;
    _attachPolicyListener(_registry);
    _selected = _initialTabSelection();
    unawaited(_prepare());
  }

  @override
  void dispose() {
    _registry?.capabilityPolicies.removeListener(_onPolicyChanged);
    super.dispose();
  }

  void _attachPolicyListener(SourceRegistry? registry) {
    if (registry == null) return;
    _seenPolicyRevision = registry.capabilityPolicies.revision(
      widget.instanceId,
    );
    registry.capabilityPolicies.removeListener(_onPolicyChanged);
    registry.capabilityPolicies.addListener(_onPolicyChanged);
  }

  void _onPolicyChanged() {
    final registry = _registry;
    if (!mounted || registry == null) return;
    final nextRev = registry.capabilityPolicies.revision(widget.instanceId);
    if (nextRev != _seenPolicyRevision) {
      _seenPolicyRevision = nextRev;
      unawaited(_prepare());
    }
  }

  ResolvedSourceBottomBar _resolveBar(SourceDescription? desc) {
    final config =
        _registry?.bottomBars.configFor(widget.instanceId) ??
        const SourceBottomBarConfig();
    // A failed first declaration is not an empty plugin. Keep the retry
    // surface mounted even if all custom destinations require a declaration.
    final failed = _preparedContext == null && _error != null;
    final bar = SourceBottomBarResolver.resolve(
      failed ? null : desc,
      failed ? const SourceBottomBarConfig() : config,
    );
    // A direct host route must work even when omitted from a customized bar.
    // Add it just for this route without changing the stored configuration.
    final section = widget.section;
    if (section != null &&
        (section == 'settings' || section == 'local') &&
        !bar.tabs.any((tab) => tab.section == section)) {
      return SourceBottomBarResolver.resolve(
        desc,
        SourceBottomBarConfig(
          customized: true,
          slots: [
            for (final tab in bar.tabs.take(kMaxSourceBottomBarSlots - 1))
              tab.slot,
            SourceBottomBarSlot.section(section),
          ],
        ),
      );
    }
    return bar;
  }

  String _initialTabSelection() {
    final cached = _registry?.cachedDescription(widget.instanceId);
    final bar = _resolveBar(cached);
    final instance = _registry?.store.instances
        .where((i) => i.id == widget.instanceId)
        .firstOrNull;
    return SourceBottomBarResolver.matchSelectedTabId(
      tabs: bar.tabs,
      description: cached,
      explicitSection: widget.section,
      parameters: widget.parameters,
      configuredStartDestination:
          instance?.config['startDestination'] as String?,
      configuredStartEntry: instance?.config['startEntry'] as String?,
      configuredStartSurface: instance?.config['startSurface'] as String?,
      savedDestination: instance?.navigation['destination'] as String?,
    );
  }

  Future<void> _prepare() async {
    final generation = ++_generation;
    SourceRegistry? registry;
    try {
      final source = await ref.read(sourceRegistryProvider.future);
      registry = source;
      if (!mounted || generation != _generation) return;
      _registry = source;
      _attachPolicyListener(source);
      if (widget.section == 'local' || widget.section == 'settings') {
        setState(() {
          _registry = registry;
          _description ??= SourceDescription.fromJson({});
          _acceptRoute();
        });
      }
      final context = source.browseSessionContext(widget.instanceId);
      final description = await source.specification(widget.instanceId);
      if (!mounted || generation != _generation) return;
      if (context != source.browseSessionContext(widget.instanceId)) {
        unawaited(_prepare());
        return;
      }
      setState(() {
        _registry = registry;
        _description = description;
        _preparedContext = context;
        _error = null;
        _acceptRoute();
        _initialTabId ??= _selected;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = error;
          if (registry != null) {
            _registry = registry;
            _description ??= SourceDescription.fromJson({});
            _acceptRoute();
          }
        });
      }
    }
  }

  void _acceptRoute() {
    final bar = _resolveBar(_description);
    final instance = _registry?.store.instances
        .where((i) => i.id == widget.instanceId)
        .firstOrNull;
    _selected = SourceBottomBarResolver.matchSelectedTabId(
      tabs: bar.tabs,
      description: _description,
      explicitSection: widget.section,
      parameters: widget.parameters,
      configuredStartDestination:
          instance?.config['startDestination'] as String?,
      configuredStartEntry: instance?.config['startEntry'] as String?,
      configuredStartSurface: instance?.config['startSurface'] as String?,
      savedDestination: instance?.navigation['destination'] as String?,
    );
    final activeTab = bar.tabs.where((t) => t.id == _selected).firstOrNull;
    if (activeTab != null && !activeTab.isLocal && !activeTab.isSettings) {
      final explicit = {...widget.parameters}
        ..remove('section')
        ..remove('tab');
      if (activeTab.section == 'personal' ||
          !_parameters.containsKey(activeTab.id) ||
          explicit.isNotEmpty) {
        _parameters[activeTab.id] = _defaultParamsForTab(activeTab, explicit);
      }
    }
  }

  Map<String, String> _defaultParamsForTab(
    ResolvedSourceBottomTab tab, [
    Map<String, String> extra = const {},
  ]) {
    return switch (tab.slot.kind) {
      SourceBottomBarSlotKind.destination => {
        ...extra,
        'destination': tab.destinationId!,
        if (tab.section != null) 'section': tab.section!,
      },
      SourceBottomBarSlotKind.entry => {
        ...extra,
        'entry': tab.entryId!,
        if (tab.destinationId != null) 'destination': tab.destinationId!,
        if (tab.section != null) 'section': tab.section!,
      },
      SourceBottomBarSlotKind.section => {
        ...extra,
        'section': tab.section ?? 'browse',
      },
    };
  }

  @override
  void didUpdateWidget(SourcePrimaryPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instanceId != widget.instanceId) {
      _attachPolicyListener(_registry);
    }
    if (_description == null &&
        _registry != null &&
        (widget.section == 'local' || widget.section == 'settings')) {
      _description = SourceDescription.fromJson({});
    }
    if (_description != null) {
      _acceptRoute();
    } else {
      _selected = _initialTabSelection();
    }
  }

  void _descriptionChanged(SourceDescription description) {
    if (_description == null || _registry == null) return;
    String signature(SourceDescription value) => jsonEncode([
      value.navigation.startDestination,
      for (final d in value.navigation.destinations)
        [d.id, d.kind, d.section, d.scope, d.label, d.entries],
      value.capabilities.operations.toList()..sort(),
    ]);
    if (signature(description) == signature(_description!)) return;
    final generation = _generation;
    final selected = _selected;
    final context = _registry!.browseSessionContext(widget.instanceId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _generation ||
          selected != _selected ||
          context != _registry!.browseSessionContext(widget.instanceId)) {
        return;
      }
      if (signature(description) == signature(_description!)) return;
      setState(() {
        _description = description;
      });
    });
  }

  void _select(String tabId, List<ResolvedSourceBottomTab> tabs) {
    final tab = tabs.where((t) => t.id == tabId).firstOrNull;
    if (tab == null) return;
    if (tab.isLocal) {
      context.go('${sourcePath(widget.instanceId)}/local');
    } else if (tab.isSettings) {
      context.go('${sourcePath(widget.instanceId)}/settings');
    } else {
      final query = <String, String>{
        'tab': tab.id,
        if (tab.slot.kind == SourceBottomBarSlotKind.destination &&
            tab.destinationId != null)
          'destination': tab.destinationId!
        else if (tab.slot.kind == SourceBottomBarSlotKind.entry &&
            tab.entryId != null)
          'entry': tab.entryId!
        else if (tab.section != null)
          'section': tab.section!,
      };
      context.go(
        Uri(
          path: sourcePath(widget.instanceId),
          queryParameters: query,
        ).toString(),
      );
    }
  }

  Widget _browserForTab(ResolvedSourceBottomTab tab) {
    final progressKey = _entryProgress.putIfAbsent(tab.id, GlobalKey.new);
    if (_description == null) {
      return SourceScaffold(
        instanceId: widget.instanceId,
        resolveDescription: false,
        title: null,
        body: _error == null
            ? SourceEntryProgress(key: progressKey)
            : SourceFailure(_error!, retry: _prepare),
      );
    }
    if (_error != null && _preparedContext == null) {
      return SourceScaffold(
        instanceId: widget.instanceId,
        resolveDescription: false,
        title: null,
        body: SourceFailure(_error!, retry: _prepare),
      );
    }
    final parameters = _parameters.putIfAbsent(
      tab.id,
      () => _defaultParamsForTab(tab),
    );
    return SourceBrowser(
      key: ValueKey((tab.id, jsonEncode(parameters), _preparedContext)),
      instanceId: widget.instanceId,
      parameters: parameters,
      showSourceName: false,
      initialDescription: _description,
      initialContext: _preparedContext,
      entryProgressKey: progressKey,
      defaultEntry:
          _defaultEntry &&
          tab.id == _initialTabId &&
          tab.slot.kind == SourceBottomBarSlotKind.section &&
          parameters.keys.every((key) => key == 'section'),
    );
  }

  Widget _settings(BuildContext context) {
    final registry = _registry;
    if (registry == null) {
      return SourceScaffold(
        instanceId: widget.instanceId,
        resolveDescription: false,
        title: null,
        body: _error == null
            ? const Center(child: CircularProgressIndicator())
            : SourceFailure(_error!, retry: _prepare),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        registry.store,
        registry.gallery,
        registry.capabilityPolicies,
      ]),
      builder: (context, _) {
        final current = registry.browseSessionContext(widget.instanceId);
        if (current != _settingsContext) _settingsPage = null;
        if (!PrimaryPageScope.isActive(context) &&
            current != _settingsContext) {
          return const SizedBox.expand();
        }
        _settingsContext = current;
        return _settingsPage ??= SourceSettings(
          widget.instanceId,
          key: ValueKey(current),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final listenables = <Listenable>[
      if (_registry != null) _registry!.bottomBars,
      if (_registry != null) _registry!.capabilityPolicies,
    ];
    Widget buildShell() {
      final resolved = _resolveBar(_description);
      final tabs = resolved.tabs;
      final selected = tabs.any((t) => t.id == _selected)
          ? _selected
          : tabs.first.id;
      return PrimaryNavigationShell(
        selected: selected,
        showSourceSwitch: true,
        instanceId: widget.instanceId,
        onSelected: (id) => _select(id, tabs),
        onDescription: _descriptionChanged,
        floatingNav: WowNavigationBar.isFloatingEnabled(
          ref,
          fallback: _description?.presentation.chrome.floatingNav ?? true,
        ),
        doubleBackToExit: _doubleBackToExitEnabled(ref),
        destinations: [
          for (final tab in tabs)
            if (tab.isLocal)
              PrimaryDestination(
                id: tab.id,
                contentIdentity: (widget.instanceId, 'local'),
                label: tab.label,
                icon: tab.icon,
                builder: (_) => SourceLocalScreen(widget.instanceId),
              )
            else if (tab.isSettings)
              PrimaryDestination(
                id: tab.id,
                contentIdentity: (widget.instanceId, _registry, 'settings'),
                label: tab.label,
                icon: tab.icon,
                builder: _settings,
              )
            else
              PrimaryDestination(
                id: tab.id,
                contentIdentity: (
                  widget.instanceId,
                  tab.id,
                  _parameters[tab.id],
                  _description,
                  _preparedContext,
                  _error,
                  _initialTabId,
                ),
                label: tab.label,
                icon: tab.icon,
                builder: (_) => _browserForTab(tab),
              ),
        ],
      );
    }

    if (listenables.isEmpty) return buildShell();
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) => buildShell(),
    );
  }
}
