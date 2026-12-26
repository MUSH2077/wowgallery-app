import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../core/preferences.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_navigation_bar.dart';
import 'creator_library_screen.dart';
import 'host_home.dart';
import 'host_settings.dart';
import 'local_favorites_screen.dart';
import 'primary_navigation.dart';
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
  String _selected = 'browse';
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
  String? _initialSection;

  @override
  void initState() {
    super.initState();
    _registry = ref.read(sourceRegistryProvider).asData?.value;
    _selected = _initialSectionSelection();
    unawaited(_prepare());
  }

  String _initialSectionSelection() {
    if (widget.section case final explicit?
        when sourcePrimarySections.contains(explicit)) {
      return explicit;
    }
    if (widget.parameters['section'] case final explicit?
        when sourcePrimarySections.contains(explicit)) {
      return explicit;
    }
    final cached = _registry?.cachedDescription(widget.instanceId);
    if (cached != null) {
      final resolved = _routeSectionFor(cached);
      if (sourcePrimarySections.contains(resolved)) return resolved;
    }
    return 'browse';
  }

  Future<void> _prepare() async {
    final generation = ++_generation;
    SourceRegistry? registry;
    try {
      final source = await ref.read(sourceRegistryProvider.future);
      registry = source;
      if (!mounted || generation != _generation) return;
      _registry = source;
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
        _initialSection ??= _selected;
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

  String _routeSection() => _routeSectionFor(_description!);

  String _routeSectionFor(SourceDescription description) {
    if (widget.section case final explicit?) return explicit;
    final tabs = description.navigation.destinations;
    final requested =
        tabs
            .where((d) => d.id == widget.parameters['destination'])
            .firstOrNull ??
        tabs
            .where((d) => d.entries.contains(widget.parameters['entry']))
            .firstOrNull;
    if (requested != null) return requested.section;
    if (widget.parameters['section'] case final explicit?) return explicit;
    final instance = _registry!.store.find(widget.instanceId);
    final navigation = instance.navigation;
    final configuredStart = instance.config['startDestination'] as String?;
    final hasConfiguredStart =
        configuredStart != null &&
        configuredStart.isNotEmpty &&
        tabs.any((d) => d.id == configuredStart && d.kind == 'browse');
    final destination = hasConfiguredStart
        ? configuredStart
        : description.navigation.startDestination ?? navigation['destination'];
    return tabs.where((d) => d.id == destination).firstOrNull?.section ??
        'browse';
  }

  void _acceptRoute() {
    _selected = _routeSection();
    if (!sourcePrimarySections.contains(_selected)) {
      _selected = 'browse';
    }
    if (_selected != 'local' && _selected != 'settings') {
      final explicit = {...widget.parameters}..remove('section');
      if (_selected == 'personal' ||
          !_parameters.containsKey(_selected) ||
          explicit.isNotEmpty) {
        _parameters[_selected] = {...explicit, 'section': _selected};
      }
    }
  }

  @override
  void didUpdateWidget(SourcePrimaryPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_description == null &&
        _registry != null &&
        (widget.section == 'local' || widget.section == 'settings')) {
      _description = SourceDescription.fromJson({});
    }
    if (_description != null) {
      _acceptRoute();
    } else if (widget.section case final explicit?
        when sourcePrimarySections.contains(explicit)) {
      _selected = explicit;
    } else if (widget.parameters['section'] case final explicit?
        when sourcePrimarySections.contains(explicit)) {
      _selected = explicit;
    }
  }

  void _descriptionChanged(SourceDescription description) {
    if (_description == null || _registry == null) return;
    String signature(SourceDescription value) => jsonEncode([
      value.navigation.startDestination,
      for (final d in value.navigation.destinations)
        [d.id, d.kind, d.section, d.scope, d.label, d.entries],
    ]);
    if (signature(description) == signature(_description!)) return;
    // A page reports after build; no duplicate describe/network read is needed.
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

  void _select(String section) {
    if (section == 'local' || section == 'settings') {
      context.go('${sourcePath(widget.instanceId)}/$section');
    } else {
      context.go(
        Uri(
          path: sourcePath(widget.instanceId),
          queryParameters: {'section': section},
        ).toString(),
      );
    }
  }

  Widget _browser(String section) {
    final progressKey = _entryProgress.putIfAbsent(section, GlobalKey.new);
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
    if (!_description!.navigation.destinations.any(
      (d) => d.kind == 'browse' && d.section == section,
    )) {
      return SourceScaffold(
        instanceId: widget.instanceId,
        description: _description,
        resolveDescription: false,
        section: section,
        title: sourcePrimaryLabel(section),
        body: Center(child: Text(ht('hNoContentMatchesTheseConditions159'))),
      );
    }
    final parameters = _parameters.putIfAbsent(
      section,
      () => {'section': section},
    );
    return SourceBrowser(
      key: ValueKey((section, jsonEncode(parameters))),
      instanceId: widget.instanceId,
      parameters: parameters,
      showSourceName: false,
      initialDescription: _description,
      initialContext: _preparedContext,
      entryProgressKey: progressKey,
      defaultEntry:
          _defaultEntry &&
          section == _initialSection &&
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
      listenable: Listenable.merge([registry.store, registry.gallery]),
      builder: (context, _) {
        final current = registry.browseSessionContext(widget.instanceId);
        if (current != _settingsContext) _settingsPage = null;
        // Retire stale credentials even offscreen, and initialize their
        // replacement only when settings becomes active again.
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
    return PrimaryNavigationShell(
      selected: _selected,
      showSourceSwitch: true,
      instanceId: widget.instanceId,
      onSelected: _select,
      onDescription: _descriptionChanged,
      floatingNav: WowNavigationBar.isFloatingEnabled(
        ref,
        fallback: _description?.presentation.chrome.floatingNav ?? true,
      ),
      doubleBackToExit: _doubleBackToExitEnabled(ref),
      destinations: [
        for (final section in sourcePrimarySections.take(3))
          PrimaryDestination(
            id: section,
            contentIdentity: (
              widget.instanceId,
              _parameters[section],
              _description,
              _preparedContext,
              _error,
              _initialSection,
            ),
            label: sourcePrimaryLabel(section),
            icon: sourcePrimaryIcon(section),
            builder: (_) => _browser(section),
          ),
        PrimaryDestination(
          id: 'local',
          contentIdentity: (widget.instanceId, 'local'),
          label: ht('hSourceLocal'),
          icon: Icons.photo_library_outlined,
          builder: (_) => SourceLocalScreen(widget.instanceId),
        ),
        PrimaryDestination(
          id: 'settings',
          contentIdentity: (widget.instanceId, _registry, 'settings'),
          label: ht('hSettings433'),
          icon: Icons.settings_outlined,
          builder: _settings,
        ),
      ],
    );
  }
}
