import '../../plugins/playback_capabilities.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/preferences.dart';
import '../../core/network/system_proxy.dart';
import '../../l10n/app_localizations_en.dart';
import '../../l10n/app_localizations_zh.dart';
import '../../l10n/host_messages.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_motion_kit.dart';
import 'plugin_capability_tree.dart';
import 'settings_template.dart';
import 'settings_summary.dart';
import 'settings_location.dart';
import 'settings_metadata.dart';
import 'settings_search_catalog.dart';
import 'source_identity_icon.dart';
import 'source_settings.dart';
import 'source_widgets.dart';
import 'video_settings.dart';

typedef SettingsControlBuilder =
    Widget Function(BuildContext, SettingsSearchControl, SourceRegistry?);

class SettingsSearchDestination {
  const SettingsSearchDestination(
    this.fallbackTitle,
    this.fallbackHint,
    this.icon,
    this.builder, {
    this.keywords = const [],
    this.titleKey,
    this.hintKey,
    this.controls = const [],
    this.controlBuilder,
  });
  final String fallbackTitle, fallbackHint;
  final String? titleKey, hintKey;
  String get title => titleKey == null ? fallbackTitle : ht(titleKey!);
  String get hint => hintKey == null ? fallbackHint : ht(hintKey!);
  final IconData icon;
  final WidgetBuilder builder;
  final List<String> keywords;
  final List<SettingsSearchControl> controls;
  final SettingsControlBuilder? controlBuilder;
}

/// Only public labels and aliases enter this index, never stored values.
final _bilingualLabels = _buildBilingualLabels();
Map<String, Set<String>> _buildBilingualLabels() {
  final values = <String, Set<String>>{};
  final en = AppLocalizationsEn(), zh = AppLocalizationsZh();
  for (final entry in hostMessageKeys.entries) {
    if (hostParameterizedMessages.contains(entry.value)) continue;
    final labels = {
      entry.key,
      entry.value,
      resolveHostMessage(en, entry.value, const []),
      resolveHostMessage(zh, entry.value, const []),
    };
    for (final label in labels) {
      values.putIfAbsent(label, () => {}).addAll(labels);
    }
  }
  return values;
}

String bilingualSettingsTerms(Iterable<String> labels) => {
  for (final label in labels) ...[label, ...?_bilingualLabels[label]],
}.join(' ').toLowerCase();

const String settingsSearchHeroTag = 'wow-settings-search-bar';

String sourceSettingsSearchHeroTag(String instanceId) =>
    'wow-source-settings-search:$instanceId';

class SettingsSearchScreen extends ConsumerStatefulWidget {
  const SettingsSearchScreen(this.destinations, {this.heroTag, super.key});
  final List<SettingsSearchDestination> destinations;
  final String? heroTag;
  @override
  ConsumerState<SettingsSearchScreen> createState() =>
      _SettingsSearchScreenState();
}

/// Inline settings search results list embedded directly inside [HostSettings]
/// so users filter settings in place without navigating to a separate page.
class SettingsInlineSearchBody extends ConsumerStatefulWidget {
  const SettingsInlineSearchBody({
    required this.query,
    required this.destinations,
    super.key,
  });

  final String query;
  final List<SettingsSearchDestination> destinations;

  @override
  ConsumerState<SettingsInlineSearchBody> createState() =>
      _SettingsInlineSearchBodyState();
}

class _SettingsInlineSearchBodyState
    extends ConsumerState<SettingsInlineSearchBody> {
  bool _opening = false;

  bool _matches(String terms) => widget.query
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .every(terms.contains);

  Future<void> _open(WidgetBuilder builder, {String? target}) async {
    if (_opening) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      await Navigator.of(context).push(
        wowBidirectionalRoute<void>(
          builder: (context) {
            final page = builder(context);
            return SettingsLocation(target: target, child: page);
          },
        ),
      );
    } finally {
      _opening = false;
      if (mounted) setState(() {});
    }
  }

  bool _active(
    SourceRegistry registry,
    String id,
    String plugin,
    String activation,
  ) {
    final current = registry.store.metadata(id);
    return identical(
          ref.read(sourceRegistryProvider).asData?.value,
          registry,
        ) &&
        current != null &&
        current.pluginId == plugin &&
        current.enabled &&
        registry.packages.pluginIds.contains(plugin) &&
        registry.packages.isEnabled(plugin) &&
        registry.packages.activationContext(plugin) == activation;
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final registry = ref.watch(sourceRegistryProvider).asData?.value;
    final preferences = ref.watch(localPreferencesProvider);
    final rows = <Widget>[];
    final groups = <Widget>[];

    for (final destination in widget.destinations) {
      if (_matches(
        bilingualSettingsTerms([
          destination.title,
          destination.hint,
          ...destination.keywords,
        ]),
      )) {
        groups.add(
          SettingsMenuTile(
            title: destination.title,
            subtitle: destination.hint,
            icon: destination.icon,
            onTap: () => _open(destination.builder),
          ),
        );
      }
      for (final control in destination.controls) {
        if (registry == null &&
            const {
              'display',
              'image',
              'manga',
              'sharing',
              'reader',
              'video',
            }.contains(control.page)) {
          continue;
        }
        final feature = control.feature;
        if (registry != null &&
            feature != null &&
            !offersVideoSetting(registry, null, feature)) {
          continue;
        }
        if (control.manualProxyOnly &&
            preferences.proxyMode != ProxyMode.manual) {
          continue;
        }
        if (!_matches(control.terms)) continue;
        rows.add(
          SettingsMenuTile(
            key: ValueKey('settings-result:${control.id}'),
            title: control.title,
            subtitle:
                '${HostStrings.messages.hSettingsSearchAppDefaults} · ${destination.title}',
            icon: destination.icon,
            onTap: () => _open(
              (context) =>
                  destination.controlBuilder?.call(
                    context,
                    control,
                    registry,
                  ) ??
                  destination.builder(context),
              target: control.id,
            ),
          ),
        );
      }
    }

    if (registry != null) {
      final locale = Localizations.localeOf(context).languageCode == 'zh'
          ? 'zh-Hans'
          : 'en';
      for (final source in registry.store.metadataInstances) {
        if (!source.enabled ||
            !registry.packages.pluginIds.contains(source.pluginId) ||
            !registry.packages.isEnabled(source.pluginId)) {
          continue;
        }
        final activation = registry.packages.activationContext(source.pluginId);
        final description = registry.cachedDescription(source.id);
        void openSource(String? section, {String? field, String? target}) {
          if (!_active(registry, source.id, source.pluginId, activation) ||
              registry.cachedDescription(source.id) != description) {
            setState(() {});
            return;
          }
          final snapshot = SourceSettingsSnapshot.capture(registry, source.id);
          _open(
            (_) => section == 'video'
                ? VideoSettings(registry, instanceId: source.id)
                : SourceSettings(
                    source.id,
                    section: section,
                    localMetadataOnly: true,
                    initialSnapshot: snapshot,
                  ),
            target: field == null ? target : 'field:$field',
          );
        }

        final catalog = registry.messageCatalogs[source.pluginId];
        if (description == null) {
          if (_matches(
            bilingualSettingsTerms([source.name, ht('hSourceSettings310')]),
          )) {
            groups.add(
              SettingsMenuTile(
                title: source.name,
                subtitle: ht('hSourceSettings310'),
                icon: Icons.extension_outlined,
                onTap: () => openSource(null),
              ),
            );
          }
          continue;
        }
        for (final field in description.settings.fields) {
          if (!searchableSettingField(field)) continue;
          final labels = [
            for (final language in ['en', 'zh-Hans'])
              ...settingFieldLabels(field, catalog, language),
            source.name,
          ];
          if (!_matches(labels.join(' ').toLowerCase())) continue;
          final localized = settingFieldLabels(field, catalog, locale);
          if (localized.first.trim().isEmpty) continue;
          final group = sourceSettingGroup(field);
          rows.add(
            SettingsMenuTile(
              key: ValueKey(
                'settings-result:${source.id}:field:${field['key']}',
              ),
              title: localized.first,
              subtitle:
                  '${HostStrings.messages.hSettingsSearchSource} · ${source.name} · ${SourceSettingsTemplate.sectionTitle(group, description)}',
              icon: Icons.tune_outlined,
              onTap: () => openSource(group, field: '${field['key']}'),
            ),
          );
        }
        for (final control in [
          ...gallerySettingControls,
          if (description.playback.supported) ...[
            ...videoControlsFor(playback: PlaybackCapabilities(description)),
            videoResetControl,
          ],
        ]) {
          final key = control.id.split(':').last;
          if (key.endsWith('Quality') &&
              description.mediaQualities.length <= 1) {
            continue;
          }
          if (!_matches('${control.terms} ${source.name.toLowerCase()}')) {
            continue;
          }
          final page = control.page == 'display' && key == 'shareTemplate'
              ? 'sharing'
              : control.page;
          rows.add(
            SettingsMenuTile(
              key: ValueKey('settings-result:${source.id}:${control.id}'),
              title: control.title,
              subtitle:
                  '${HostStrings.messages.hSettingsSearchSource} · ${source.name} · ${SourceSettingsTemplate.sectionTitle(page, description)}',
              icon: Icons.tune_outlined,
              onTap: () => openSource(page, target: control.id),
            ),
          );
        }
        for (final group in SourceSettingsTemplate.groups(description)) {
          for (final entry in group.entries) {
            if (entry.action != null ||
                entry.id == 'local-tags' ||
                entry.id == 'blocking' ||
                entry.id == 'application-download') {
              continue;
            }
            final unknown = [
              for (final field in description.settings.fields)
                if (sourceSettingGroup(field) == entry.id &&
                    !searchableSettingField(field) &&
                    field['hidden'] != true &&
                    field['visible'] != false)
                  for (final language in ['en', 'zh-Hans'])
                    ...settingFieldLabels(field, catalog, language),
            ];
            if (!_matches(
              bilingualSettingsTerms([
                source.name,
                entry.title,
                entry.hint,
                ...unknown,
              ]),
            )) {
              continue;
            }
            groups.add(
              SettingsMenuTile(
                title: entry.title,
                subtitle: '${source.name} · ${entry.hint}',
                icon: entry.icon,
                onTap: () => openSource(entry.id),
              ),
            );
          }
        }
      }
    }

    if (rows.isEmpty && groups.isEmpty) {
      return SettingsPageBody(
        children: [
          WowEmptyState(
            icon: Icons.search_off_rounded,
            title: ht('hSettingsSearchEmpty'),
            subtitle: ht('hOpsSearchHint'),
          ),
        ],
      );
    }

    return SettingsPageBody(
      children: [
        if (rows.isNotEmpty)
          SettingsGroup(
            HostStrings.messages.hSettingsSearchAppDefaults,
            children: rows,
          ),
        if (groups.isNotEmpty)
          SettingsGroup(ht('hSettings433'), children: groups),
      ],
    );
  }
}

class _SettingsSearchScreenState extends ConsumerState<SettingsSearchScreen> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  bool _opening = false;
  @override
  void initState() {
    super.initState();
    _query.addListener(_changed);
  }

  void _changed() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _matches(String terms) => _query.text
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .every(terms.contains);

  Future<void> _open(WidgetBuilder builder, {String? target}) async {
    if (_opening) return;
    _opening = true;
    FocusScope.of(context).unfocus();
    try {
      await Navigator.of(context).push(
        wowBidirectionalRoute<void>(
          builder: (context) {
            final page = builder(context);
            return SettingsLocation(target: target, child: page);
          },
        ),
      );
    } finally {
      _opening = false;
      if (mounted) setState(() {});
    }
  }

  bool _active(
    SourceRegistry registry,
    String id,
    String plugin,
    String activation,
  ) {
    final current = registry.store.metadata(id);
    return identical(
          ref.read(sourceRegistryProvider).asData?.value,
          registry,
        ) &&
        current != null &&
        current.pluginId == plugin &&
        current.enabled &&
        registry.packages.pluginIds.contains(plugin) &&
        registry.packages.isEnabled(plugin) &&
        registry.packages.activationContext(plugin) == activation;
  }

  List<Widget> _results(
    SourceRegistry? registry,
    LocalAppPreferences preferences,
  ) {
    final rows = <Widget>[];
    final groups = <Widget>[];
    final searching = _query.text.trim().isNotEmpty;
    for (final destination in widget.destinations) {
      if (_matches(
        bilingualSettingsTerms([
          destination.title,
          destination.hint,
          ...destination.keywords,
        ]),
      )) {
        groups.add(
          SettingsMenuTile(
            title: destination.title,
            subtitle: destination.hint,
            icon: destination.icon,
            onTap: () => _open(destination.builder),
          ),
        );
      }
      if (!searching) continue;
      for (final control in destination.controls) {
        if (registry == null &&
            const {
              'display',
              'image',
              'manga',
              'sharing',
              'reader',
              'video',
            }.contains(control.page)) {
          continue;
        }
        final feature = control.feature;
        if (registry != null &&
            feature != null &&
            !offersVideoSetting(registry, null, feature)) {
          continue;
        }
        if (control.manualProxyOnly &&
            preferences.proxyMode != ProxyMode.manual) {
          continue;
        }
        if (!_matches(control.terms)) continue;
        rows.add(
          SettingsMenuTile(
            key: ValueKey('settings-result:${control.id}'),
            title: control.title,
            subtitle:
                '${HostStrings.messages.hSettingsSearchAppDefaults} · ${destination.title}',
            icon: destination.icon,
            onTap: () => _open(
              (context) =>
                  destination.controlBuilder?.call(
                    context,
                    control,
                    registry,
                  ) ??
                  destination.builder(context),
              target: control.id,
            ),
          ),
        );
      }
    }
    if (registry == null) return [...rows, ...groups];
    final locale = Localizations.localeOf(context).languageCode == 'zh'
        ? 'zh-Hans'
        : 'en';
    for (final source in registry.store.metadataInstances) {
      if (!source.enabled ||
          !registry.packages.pluginIds.contains(source.pluginId) ||
          !registry.packages.isEnabled(source.pluginId)) {
        continue;
      }
      final activation = registry.packages.activationContext(source.pluginId);
      final description = registry.cachedDescription(source.id);
      void openSource(String? section, {String? field, String? target}) {
        if (!_active(registry, source.id, source.pluginId, activation) ||
            registry.cachedDescription(source.id) != description) {
          setState(() {});
          return;
        }
        final snapshot = SourceSettingsSnapshot.capture(registry, source.id);
        _open(
          (_) => section == 'video'
              ? VideoSettings(registry, instanceId: source.id)
              : SourceSettings(
                  source.id,
                  section: section,
                  localMetadataOnly: true,
                  initialSnapshot: snapshot,
                ),
          target: field == null ? target : 'field:$field',
        );
      }

      final catalog = registry.messageCatalogs[source.pluginId];
      if (description == null) {
        if (_matches(
          bilingualSettingsTerms([source.name, ht('hSourceSettings310')]),
        )) {
          groups.add(
            SettingsMenuTile(
              title: source.name,
              subtitle: ht('hSourceSettings310'),
              icon: Icons.extension_outlined,
              onTap: () => openSource(null),
            ),
          );
        }
        continue;
      }
      for (final field in description.settings.fields) {
        if (!searchableSettingField(field)) continue;
        final labels = [
          for (final language in ['en', 'zh-Hans'])
            ...settingFieldLabels(field, catalog, language),
          source.name,
        ];
        if (!searching || !_matches(labels.join(' ').toLowerCase())) continue;
        final localized = settingFieldLabels(field, catalog, locale);
        if (localized.first.trim().isEmpty) continue;
        final group = sourceSettingGroup(field);
        rows.add(
          SettingsMenuTile(
            key: ValueKey('settings-result:${source.id}:field:${field['key']}'),
            title: localized.first,
            subtitle:
                '${HostStrings.messages.hSettingsSearchSource} · ${source.name} · ${SourceSettingsTemplate.sectionTitle(group, description)}',
            icon: Icons.tune_outlined,
            onTap: () => openSource(group, field: '${field['key']}'),
          ),
        );
      }
      if (searching) {
        for (final control in [
          ...gallerySettingControls,
          if (description.playback.supported) ...[
            ...videoControlsFor(playback: PlaybackCapabilities(description)),
            videoResetControl,
          ],
        ]) {
          final key = control.id.split(':').last;
          if (key.endsWith('Quality') &&
              description.mediaQualities.length <= 1) {
            continue;
          }
          if (!_matches('${control.terms} ${source.name.toLowerCase()}')) {
            continue;
          }
          final page = control.page == 'display' && key == 'shareTemplate'
              ? 'sharing'
              : control.page;
          rows.add(
            SettingsMenuTile(
              key: ValueKey('settings-result:${source.id}:${control.id}'),
              title: control.title,
              subtitle:
                  '${HostStrings.messages.hSettingsSearchSource} · ${source.name} · ${SourceSettingsTemplate.sectionTitle(page, description)}',
              icon: Icons.tune_outlined,
              onTap: () => openSource(page, target: control.id),
            ),
          );
        }
      }
      for (final group in SourceSettingsTemplate.groups(description)) {
        for (final entry in group.entries) {
          if (entry.action != null || entry.id == 'application-download') {
            continue;
          }
          final unknown = [
            for (final field in description.settings.fields)
              if (sourceSettingGroup(field) == entry.id &&
                  !searchableSettingField(field) &&
                  field['hidden'] != true &&
                  field['visible'] != false)
                for (final language in ['en', 'zh-Hans'])
                  ...settingFieldLabels(field, catalog, language),
          ];
          if (!_matches(
            bilingualSettingsTerms([
              source.name,
              entry.title,
              entry.hint,
              ...unknown,
            ]),
          )) {
            continue;
          }
          groups.add(
            SettingsMenuTile(
              title: entry.title,
              subtitle: '${source.name} · ${entry.hint}',
              icon: entry.icon,
              onTap: () => openSource(entry.id),
            ),
          );
        }
      }
    }
    final sections = <Widget>[
      if (rows.isNotEmpty)
        SettingsGroup(
          HostStrings.messages.hSettingsSearchAppDefaults,
          children: rows,
        ),
      if (groups.isNotEmpty)
        SettingsGroup(ht('hSettings433'), children: groups),
    ];
    return sections;
  }

  Widget _body(
    SourceRegistry? registry,
    LocalAppPreferences preferences, {
    Object? error,
    bool loading = false,
  }) {
    final rows = _results(registry, preferences);
    if (error != null) {
      rows.add(
        SourceFailure(
          error,
          retry: () => ref.invalidate(sourceRegistryProvider),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space16,
            WowDesignTokens.space12,
            WowDesignTokens.space16,
            WowDesignTokens.space8,
          ),
          child: WowSearchHero(
            tag: widget.heroTag ?? settingsSearchHeroTag,
            child: WowSearchBar(
              fieldKey: const ValueKey('settings-search-query'),
              clearKey: const ValueKey('settings-search-clear'),
              controller: _query,
              autofocus: true,
              hintText: ht('hOpsSearchHint'),
              onSubmitted: () => FocusScope.of(context).unfocus(),
            ),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        Expanded(
          child: rows.isEmpty
              ? WowEmptyState(
                  key: const ValueKey('settings-search-empty'),
                  icon: Icons.search_off_rounded,
                  title: HostStrings.messages.hSettingsSearchEmpty,
                )
              : SettingsPageBody(controller: _scroll, children: rows),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final preferences = ref.watch(localPreferencesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(ht('hOpsSettingsSearch'))),
      body: ref
          .watch(sourceRegistryProvider)
          .when(
            loading: () => _body(null, preferences, loading: true),
            error: (error, _) => _body(null, preferences, error: error),
            data: (registry) => SettingsMetadataBuilder(
              registry: registry,
              builder: (context) => _body(registry, preferences),
            ),
          ),
    );
  }
}

class PluginCapabilityIndex extends ConsumerStatefulWidget {
  const PluginCapabilityIndex({super.key});
  @override
  ConsumerState<PluginCapabilityIndex> createState() =>
      _PluginCapabilityIndexState();
}

class _PluginCapabilityIndexState extends ConsumerState<PluginCapabilityIndex> {
  CapabilityFilter _filter = CapabilityFilter.all;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    return Scaffold(
      appBar: AppBar(
        title: Text(ht('hSettingsCapabilitiesTitle')),
        actions: [
          SettingsHelpAction([ht('hOpsCapabilitiesHint'), ht('hOpsAuthNote')]),
        ],
      ),
      body: ref
          .watch(sourceRegistryProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => SourceFailure(e),
            data: (registry) => SettingsMetadataBuilder(
              registry: registry,
              builder: (context) => SettingsPageBody(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: WowDesignTokens.space12,
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final entry in <(CapabilityFilter, String)>[
                            (CapabilityFilter.all, isZh ? '全部能力' : 'All'),
                            (
                              CapabilityFilter.supportedOnly,
                              isZh ? '仅已支持' : 'Supported',
                            ),
                            (
                              CapabilityFilter.readOnly,
                              isZh ? '仅只读' : 'Read only',
                            ),
                            (
                              CapabilityFilter.writeOnly,
                              isZh ? '含写操作' : 'Write actions',
                            ),
                          ]) ...[
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(entry.$2),
                              selected: _filter == entry.$1,
                              onSelected: (_) =>
                                  setState(() => _filter = entry.$1),
                            ),
                            const SizedBox(width: WowDesignTokens.space8),
                          ],
                        ],
                      ),
                    ),
                  ),
                  ..._packageCards(registry, isZh),
                ],
              ),
            ),
          ),
    );
  }

  Iterable<Widget> _packageCards(SourceRegistry registry, bool isZh) sync* {
    final packages = <String, List<_Instance>>{};
    for (final instance in registry.store.metadataInstances) {
      (packages[instance.pluginId] ??= []).add(instance);
    }
    for (final id in registry.packages.pluginIds) {
      packages.putIfAbsent(id, () => []);
    }
    for (final entry in packages.entries) {
      final id = entry.key;
      if (entry.value.length > 1) {
        yield Padding(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space12,
            WowDesignTokens.space8,
            WowDesignTokens.space12,
            WowDesignTokens.space4,
          ),
          child: Text(
            id,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: WowDesignTokens.of(context).muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      }
      for (final source in <_Instance?>[
        ...entry.value,
        if (entry.value.isEmpty) null,
      ]) {
        yield _PluginCapabilityCard(
          key: ValueKey((id, source?.id)),
          registry: registry,
          pluginId: id,
          source: source,
          filter: _filter,
          isZh: isZh,
        );
      }
    }
  }
}

typedef _Instance = ({String id, String name, String pluginId, bool enabled});

class _PluginCapabilityCard extends ConsumerStatefulWidget {
  const _PluginCapabilityCard({
    required this.registry,
    required this.pluginId,
    required this.source,
    required this.filter,
    required this.isZh,
    super.key,
  });
  final SourceRegistry registry;
  final String pluginId;
  final _Instance? source;
  final CapabilityFilter filter;
  final bool isZh;
  @override
  ConsumerState<_PluginCapabilityCard> createState() =>
      _PluginCapabilityCardState();
}

class _PluginCapabilityCardState extends ConsumerState<_PluginCapabilityCard> {
  Future<SourceDescription>? _local;
  Object? _scope;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final registry = widget.registry;
    final plugin = widget.pluginId;
    final id = widget.source?.id;
    final cached = id == null ? null : registry.cachedDescription(id);
    final metadata = ref.watch(inspectedManifestProvider((registry, plugin)));
    final manifest = metadata.isLoading ? null : metadata.asData?.value;
    final scope = (
      registry,
      registry.packages.activationEpoch(plugin),
      id,
      id == null ? null : registry.browseSessionContext(id),
      cached,
      widget.isZh,
    );
    if (_scope != scope) {
      _scope = scope;
      _local = null;
    }
    final readLocal =
        _expanded &&
        cached == null &&
        manifest != null &&
        registry.packages.isEnabled(plugin) &&
        widget.source?.enabled != false;
    if (readLocal) {
      _local ??= id == null
          ? registry.localPluginSpecification(plugin)
          : registry.localSpecification(id);
    }
    return FutureBuilder<SourceDescription>(
      future: readLocal ? _local : null,
      builder: (context, snapshot) {
        final settled =
            readLocal && snapshot.connectionState == ConnectionState.done;
        return _card(
          context,
          manifest,
          manifest == null ? null : cached ?? (settled ? snapshot.data : null),
          live: manifest != null && cached != null,
          failed:
              metadata.hasError ||
              (!metadata.isLoading && manifest == null) ||
              (settled && snapshot.hasError),
        );
      },
    );
  }

  Widget _card(
    BuildContext context,
    PluginManifest? manifest,
    SourceDescription? description, {
    required bool live,
    required bool failed,
  }) {
    final registry = widget.registry;
    final source = widget.source;
    final pluginId = widget.pluginId;
    final filter = widget.filter;
    final isZh = widget.isZh;
    final theme = Theme.of(context);
    final profile = PluginCapabilityProfile.build(
      description: description,
      manifest: manifest,
      isZh: isZh,
    );
    final visibleGroups = profile.filteredGroups(filter);
    final disabled =
        source?.enabled == false || !registry.packages.isEnabled(pluginId);
    final needsLogin = source != null && registry.accountNeedsLogin(source.id);
    final policy = source == null
        ? null
        : registry.capabilityPolicies.policyFor(source.id);
    final statusText = !registry.packages.pluginIds.contains(pluginId)
        ? (isZh ? '缺少插件' : 'Plugin missing')
        : disabled
        ? ht('hOpsSourceDisabled')
        : failed
        ? (isZh ? '本地声明不可用' : 'Local declaration unavailable')
        : source == null
        ? (isZh ? '已安装 · 未配置' : 'Installed · Not configured')
        : needsLogin
        ? ht('hOpsSignInRequired')
        : !live
        ? ht('hMixedPendingConfirmation')
        : isZh
        ? '已声明 ${profile.supportedCount} 项 · 读 ${profile.supportedReadCount} · 写 ${profile.supportedWriteCount}'
        : '${profile.supportedCount} declared · R ${profile.supportedReadCount} · W ${profile.supportedWriteCount}';

    return WowSettingsCard(
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        onExpansionChanged: (open) => setState(() => _expanded = open),
        leading: source != null
            ? SourceIdentityIcon(source.id)
            : manifest != null
            ? SourceIdentityIcon.branding(manifest.branding, size: 28)
            : const Icon(Icons.extension_outlined),
        title: Row(
          children: [
            Flexible(
              child: Text(
                source?.name ??
                    manifest?.nameFor(isZh ? 'zh-Hans' : 'en') ??
                    pluginId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (policy?.readOnly == true) ...[
              const SizedBox(width: 6),
              WowStatusBadge(
                label: isZh ? '只读' : 'Read-only',
                color: theme.colorScheme.primary,
              ),
            ] else if (policy != null && !policy.isDefault) ...[
              const SizedBox(width: 6),
              WowStatusBadge(
                label: isZh ? '已裁剪' : 'Custom',
                color: theme.colorScheme.tertiary,
              ),
            ],
            if (manifest?.role == SourcePluginRole.imageSearch) ...[
              const SizedBox(width: 6),
              WowStatusBadge(
                label: isZh ? '搜图服务' : 'Image Search',
                color: theme.colorScheme.secondary,
              ),
            ],
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            statusText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: disabled || needsLogin
                  ? theme.colorScheme.error
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        children: [
          if (source != null)
            ListTile(
              key: ValueKey('capability-index-manage:${source.id}'),
              dense: true,
              leading: Icon(
                Icons.tune_rounded,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              title: Text(
                isZh ? '管理此实例能力与只读模式' : 'Configure Instance Capabilities',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
              onTap: () => Navigator.of(context).push(
                wowBidirectionalRoute<void>(
                  builder: (_) =>
                      SourceSettings(source.id, section: 'capabilities'),
                ),
              ),
            ),
          if (!live && source != null)
            ListTile(
              dense: true,
              leading: Icon(
                Icons.info_outline,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              title: Text(ht('hOpsNotInspected')),
            ),
          if (!live && description != null)
            ListTile(
              title: Text(
                isZh
                    ? '本地声明，实际权限以当前账号为准'
                    : 'Local declaration. Account access is unconfirmed.',
              ),
            ),
          if (description != null && visibleGroups.isEmpty)
            ListTile(
              dense: true,
              title: Text(
                isZh
                    ? '当前筛选条件下无匹配能力'
                    : 'No capabilities match the current filter',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final group in visibleGroups)
            _CapabilityParentTile(group: group, isZh: isZh),
          if (description != null || manifest != null)
            ExpansionTile(
              dense: true,
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              leading: Icon(
                Icons.code_rounded,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              title: Text(
                ht('hSettingsTechnical'),
                style: theme.textTheme.bodyMedium,
              ),
              children: [
                ListTile(
                  dense: true,
                  title: Text(isZh ? '插件标识' : 'Plugin ID'),
                  subtitle: Text(
                    manifest == null
                        ? pluginId
                        : '$pluginId · v${manifest.version}',
                  ),
                ),
                if (description != null)
                  ListTile(
                    dense: true,
                    title: Text(ht('hOpsSupported')),
                    subtitle: SelectableText(
                      (description.capabilities.operations.toList()..sort())
                          .join(', '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (manifest != null && manifest.domains.isNotEmpty)
                  ListTile(
                    dense: true,
                    title: Text(isZh ? '授权域名' : 'Authorized domains'),
                    subtitle: Text(
                      manifest.domains.join(', '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (manifest != null &&
                    manifest.requiredHostCapabilities.isNotEmpty)
                  ListTile(
                    dense: true,
                    title: Text(isZh ? '依赖宿主能力' : 'Required host APIs'),
                    subtitle: Text(
                      manifest.requiredHostCapabilities.join(', '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          if (source != null &&
              !disabled &&
              description?.auth.kind != 'none') ...[
            const Divider(height: 1),
            ListTile(
              dense: true,
              leading: const Icon(Icons.manage_accounts_outlined, size: 18),
              title: Text(ht('hAccountAndAuthorization644')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SourceSettings(
                    source.id,
                    section: 'account',
                    localMetadataOnly: true,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CapabilityParentTile extends StatelessWidget {
  const _CapabilityParentTile({required this.group, required this.isZh});

  final CapabilityGroup group;
  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WowDesignTokens.of(context);
    final hasRead = group.supportedReadCount > 0;
    final hasWrite = group.supportedWriteCount > 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: WowDesignTokens.space8),
      child: Material(
        color: tokens.subtle,
        borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          initiallyExpanded: group.supportedCount > 0,
          dense: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          leading: Icon(
            group.icon,
            size: 18,
            color: group.supportedCount > 0
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant,
          ),
          title: Text(
            group.title,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${group.supportedCount}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (hasRead)
                  _CapabilityAccessPill(
                    CapabilityAccess.read,
                    isZh: isZh,
                    count: group.supportedReadCount,
                  ),
                if (hasWrite)
                  _CapabilityAccessPill(
                    CapabilityAccess.write,
                    isZh: isZh,
                    count: group.supportedWriteCount,
                  ),
              ],
            ),
          ),
          children: [
            for (final leaf in group.leaves)
              _CapabilityLeafRow(leaf: leaf, isZh: isZh),
            for (final subgroup in group.subgroups)
              _CapabilitySubgroupSection(subgroup: subgroup, isZh: isZh),
          ],
        ),
      ),
    );
  }
}

class _CapabilitySubgroupSection extends StatelessWidget {
  const _CapabilitySubgroupSection({
    required this.subgroup,
    required this.isZh,
  });

  final CapabilityGroup subgroup;
  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: theme.colorScheme.primary.withValues(alpha: 0.35),
              width: 2,
            ),
          ),
        ),
        padding: const EdgeInsets.only(left: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(
                    subgroup.icon,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      subgroup.title,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Text(
                    '${subgroup.supportedCount}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            for (final leaf in subgroup.leaves)
              _CapabilityLeafRow(leaf: leaf, isZh: isZh),
          ],
        ),
      ),
    );
  }
}

class _CapabilityLeafRow extends StatelessWidget {
  const _CapabilityLeafRow({required this.leaf, required this.isZh});

  final CapabilityLeaf leaf;
  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final okColor = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final muted = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.65);
    final caption = <String>[
      if (leaf.detail != null && leaf.detail!.trim().isNotEmpty) leaf.detail!,
      if (!leaf.supported && leaf.detail == null)
        isZh ? '当前不可用' : 'Currently unavailable',
      if (leaf.supported && leaf.technicalIds.isNotEmpty)
        leaf.technicalIds.join(' · '),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              leaf.supported
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked,
              size: 16,
              color: leaf.supported ? okColor : muted,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  leaf.title,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: leaf.supported
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: leaf.supported
                        ? FontWeight.w500
                        : FontWeight.w400,
                  ),
                ),
                if (caption.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(
                      caption,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: muted,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Opacity(
            opacity: leaf.supported ? 1 : 0.48,
            child: _CapabilityAccessPill(leaf.access, isZh: isZh),
          ),
        ],
      ),
    );
  }
}

class _CapabilityAccessPill extends StatelessWidget {
  const _CapabilityAccessPill(this.access, {required this.isZh, this.count});

  final CapabilityAccess access;
  final bool isZh;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = WowDesignTokens.of(context);
    final Color accent;
    final String baseLabel;
    switch (access) {
      case CapabilityAccess.read:
        accent = tokens.accent;
        baseLabel = isZh ? '读' : 'R';
      case CapabilityAccess.write:
        accent = tokens.warning;
        baseLabel = isZh ? '写' : 'W';
      case CapabilityAccess.readWrite:
        accent = isDark ? const Color(0xFFC084FC) : const Color(0xFF7E22CE);
        baseLabel = isZh ? '读/写' : 'R/W';
      case CapabilityAccess.local:
      case CapabilityAccess.permission:
      case CapabilityAccess.transfer:
      case CapabilityAccess.action:
        accent = tokens.muted;
        baseLabel = switch (access) {
          CapabilityAccess.local => isZh ? '本机' : 'Local',
          CapabilityAccess.permission => isZh ? '权限' : 'Grant',
          CapabilityAccess.transfer => isZh ? '外发' : 'Send',
          _ => isZh ? '操作' : 'Action',
        };
    }
    final label = count == null ? baseLabel : '$baseLabel $count';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.55 : 0.42),
          width: 0.75,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w700,
          color: accent,
        ),
      ),
    );
  }
}
