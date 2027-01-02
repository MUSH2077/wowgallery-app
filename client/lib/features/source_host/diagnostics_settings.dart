import 'settings_location.dart';
import 'settings_search_catalog.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/host_diagnostics.dart';
import '../../core/diagnostic_summary.dart';
import '../../core/diagnostic_frames.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import 'settings_template.dart';
import 'settings_summary.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

class DiagnosticsSettings extends ConsumerWidget {
  const DiagnosticsSettings({super.key});

  Future<Map<String, String>> _versions(SourceRegistry registry) async => {
    for (final id in registry.packages.pluginIds)
      if (await registry.packages.inspect(id) case final package?)
        id: package.manifest.version,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(ht('hOpsDiagnostics')),
        actions: [
          SettingsHelpAction([ht('hOpsDiagnosticsHint'), ht('hOpsFrameHint')]),
        ],
      ),
      body: ref
          .watch(sourceRegistryProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => SourceFailure(e),
            data: (registry) =>
                _DiagnosticsBody(registry, () => _versions(registry)),
          ),
    );
  }
}

class _DiagnosticsBody extends StatefulWidget {
  const _DiagnosticsBody(this.registry, this.versions);
  final SourceRegistry registry;
  final Future<Map<String, String>> Function() versions;
  @override
  State<_DiagnosticsBody> createState() => _DiagnosticsBodyState();
}

class _DiagnosticsBodyState extends State<_DiagnosticsBody>
    with WidgetsBindingObserver {
  bool _busy = false;
  String? _instance, _operation;
  DiagnosticOutcome? _outcome;
  final _frames = DiagnosticFrameCapture();
  Map<String, String>? _versions;
  Object? _versionsError;
  bool _versionsStarted = false, _versionsLoading = false;
  Future<void> _loadVersions() async {
    if (_versionsLoading) return;
    setState(() {
      _versionsStarted = true;
      _versionsLoading = true;
      _versionsError = null;
    });
    try {
      final versions = await widget.versions();
      if (mounted) setState(() => _versions = versions);
    } catch (error) {
      if (mounted) setState(() => _versionsError = error);
    } finally {
      if (mounted) setState(() => _versionsLoading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.registry.diagnostics.addListener(_collectionChanged);
  }

  void _collectionChanged() {
    if (!widget.registry.diagnostics.enabled) _frames.clear();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _frames.stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _frames.stop();
  }

  @override
  void dispose() {
    widget.registry.diagnostics.removeListener(_collectionChanged);
    WidgetsBinding.instance.removeObserver(this);
    _frames.dispose();
    super.dispose();
  }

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

  Future<void> _export() async {
    // Snapshot first: disable/account changes while the document picker is open
    // cannot append new events to an already approved export.
    final report = jsonMap(jsonDecode(widget.registry.diagnostics.export()));
    report['frameCapture'] = _frames.export();
    report['sdk'] = pluginSdkVersion;
    report['plugins'] = await widget.versions();
    final saved =
        await const MethodChannel(
          'io.wowgallery.wowgallery/local_storage',
        ).invokeMethod<bool>('exportSettings', {
          'json': const JsonEncoder.withIndent('  ').convert(report),
          'name': 'wowgallery-diagnostics.json',
        });
    if (mounted && saved == true) {
      showWowToast(context, ht('hCompleted589'), tone: WowToastTone.success);
    }
  }

  Future<void> _confirmClear() async {
    final confirmed = await showWowConfirmDialog(
      context: context,
      title: ht('hOpsClear'),
      confirmLabel: ht('hOpsClear'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    widget.registry.diagnostics.clear();
    _frames.clear();
    showWowToast(context, ht('hCompleted589'), tone: WowToastTone.success);
  }

  Color _outcomeColor(WowDesignTokens tokens, DiagnosticOutcome outcome) =>
      switch (outcome) {
        DiagnosticOutcome.success => tokens.success,
        DiagnosticOutcome.cancelled => tokens.warning,
        _ => tokens.danger,
      };

  Future<void> _inspectEvent(
    BuildContext context,
    DiagnosticEvent event,
    int alias,
  ) async {
    final details = [
      '${ht('hOpsDiagnosticOperation')}: ${event.operation}',
      'Phase: ${event.phase.name}',
      '${ht('hOpsDiagnosticOutcome')}: ${event.outcome.name}',
      '${ht('hOpsDiagnosticSource')}: #$alias',
      '${ht('hOpsInteraction')}: ${event.interaction}',
      'Elapsed: ${HostStrings.number(event.elapsedMs)} ms',
      if (event.cacheHit) '${ht('hOpsCacheHit')}: true',
      if (event.errorCode != null) 'Error: ${event.errorCode}',
      if (event.cancellationReason != null)
        'Reason: ${event.cancellationReason}',
      'At: ${HostStrings.date(event.at)}',
    ].join('\n');
    await showWowFormSheet<void>(
      context: context,
      builder: (sheet) => WowFormSheet(
        title: event.operation,
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            WowDesignTokens.space20,
            WowDesignTokens.space8,
            WowDesignTokens.space20,
            WowDesignTokens.space16,
          ),
          child: SelectableText(
            details,
            style: Theme.of(sheet).textTheme.bodyMedium?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
              height: 1.5,
            ),
          ),
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(ht('hCopyLink209')),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: details));
                if (sheet.mounted) Navigator.pop(sheet);
                if (context.mounted) {
                  showWowToast(
                    context,
                    ht('hCompleted589'),
                    tone: WowToastTone.success,
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.registry.diagnostics, _frames]),
    builder: (context, _) {
      final tokens = WowDesignTokens.of(context);
      final theme = Theme.of(context);
      final log = widget.registry.diagnostics;
      final aliases = <String, int>{};
      for (final e in log.events) {
        aliases.putIfAbsent(e.instance, () => aliases.length + 1);
      }
      final operations = log.events.map((e) => e.operation).toSet().toList()
        ..sort();
      final filter = DiagnosticFilter(
        instance: aliases.containsKey(_instance) ? _instance : null,
        operation: operations.contains(_operation) ? _operation : null,
        outcome: _outcome,
      );
      final events = log.events.where(filter.accepts).toList();
      final summary = DiagnosticSummary(events);
      final hasFilters =
          filter.instance != null ||
          filter.operation != null ||
          filter.outcome != null;
      final hasData = log.events.isNotEmpty || _frames.frames.isNotEmpty;
      return SettingsPageBody(
        children: [
          SettingsGroup(
            '',
            children: [
              SettingAnchor(
                'app.diagnostics',
                child: settingsSwitchTile(
                  key: const ValueKey('diagnostics-enabled'),
                  title: Text(hostSettingTitle('app.diagnostics')),
                  subtitle: Text(
                    ht(log.enabled ? 'hSettingsEnabled' : 'hSettingsDisabled'),
                  ),
                  value: log.enabled,
                  onChanged: _busy
                      ? null
                      : (v) => _perform(() => log.setEnabled(v)),
                ),
              ),
            ],
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(bottom: WowDesignTokens.space12),
              child: LinearProgressIndicator(),
            ),
          SettingsMetrics.rich([
            SettingsMetricItem(
              label: '${ht('hOpsSamples')}: ${summary.samples}',
              value: HostStrings.number(summary.samples),
              subtitle:
                  '${ht('hOpsCacheHit')}: ${summary.cacheHits}\np50 ${summary.p50} / p95 ${summary.p95} ms',
            ),
            SettingsMetricItem(
              label: '${ht('hOpsFailed')} / ${ht('hOpsCancelled')}',
              value: '${summary.failed} / ${summary.cancelled}',
              accent: summary.failed > 0
                  ? tokens.danger
                  : summary.cancelled > 0
                  ? tokens.warning
                  : null,
            ),
          ]),
          SettingsGroup(
            '',
            children: [
              ExpansionTile(
                leading: const Icon(Icons.filter_list_rounded, size: 20),
                title: Text(ht('hSettingsFilters')),
                trailing: hasFilters
                    ? WowStatusBadge(
                        label: [
                          if (filter.instance != null)
                            '#${aliases[filter.instance]}',
                          if (filter.operation != null) filter.operation!,
                          if (filter.outcome != null) filter.outcome!.name,
                        ].join(' · '),
                        color: tokens.accent,
                      )
                    : null,
                childrenPadding: const EdgeInsets.fromLTRB(
                  WowDesignTokens.space16,
                  WowDesignTokens.space4,
                  WowDesignTokens.space16,
                  WowDesignTokens.space16,
                ),
                children: [
                  DropdownButtonFormField<String>(
                    key: ValueKey((
                      'diagnostic-instance',
                      _instance,
                      aliases.keys.join(),
                    )),
                    initialValue: aliases.containsKey(_instance)
                        ? _instance
                        : '',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: ht('hOpsDiagnosticSource'),
                    ),
                    items: [
                      DropdownMenuItem(value: '', child: Text(ht('hAll400'))),
                      for (final e in aliases.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Text('#${e.value}'),
                        ),
                    ],
                    onChanged: (v) =>
                        setState(() => _instance = v == '' ? null : v),
                  ),
                  const SizedBox(height: WowDesignTokens.space12),
                  DropdownButtonFormField<String>(
                    key: ValueKey((
                      'diagnostic-operation',
                      _operation,
                      operations.join(),
                    )),
                    initialValue: operations.contains(_operation)
                        ? _operation
                        : '',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: ht('hOpsDiagnosticOperation'),
                    ),
                    items: [
                      DropdownMenuItem(value: '', child: Text(ht('hAll400'))),
                      for (final op in operations)
                        DropdownMenuItem(value: op, child: Text(op)),
                    ],
                    onChanged: (v) =>
                        setState(() => _operation = v == '' ? null : v),
                  ),
                  const SizedBox(height: WowDesignTokens.space12),
                  DropdownButtonFormField<DiagnosticOutcome?>(
                    initialValue: _outcome,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: ht('hOpsDiagnosticOutcome'),
                    ),
                    items: [
                      DropdownMenuItem(value: null, child: Text(ht('hAll400'))),
                      for (final outcome in DiagnosticOutcome.values)
                        DropdownMenuItem(
                          value: outcome,
                          child: Text(outcome.name),
                        ),
                    ],
                    onChanged: (v) => setState(() => _outcome = v),
                  ),
                  if (hasFilters) ...[
                    const SizedBox(height: WowDesignTokens.space8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: () => setState(() {
                          _instance = null;
                          _operation = null;
                          _outcome = null;
                        }),
                        child: Text(ht('hBrowseResetFilters')),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          SettingsGroup(
            '',
            children: [
              ExpansionTile(
                leading: Icon(
                  Icons.speed_rounded,
                  size: 20,
                  color: _frames.active ? tokens.accent : null,
                ),
                title: Text(ht('hOpsFrameCapture')),
                subtitle: Text(
                  '${ht('hOpsSamples')}: ${_frames.frames.length}',
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(
                  WowDesignTokens.space16,
                  0,
                  WowDesignTokens.space16,
                  WowDesignTokens.space16,
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: WowDesignTokens.space12,
                    ),
                    child: Text(
                      '${_frames.refreshRate.toStringAsFixed(1)} Hz · UI ${_frames.slowBuild} · Raster ${_frames.slowRaster} · total ${_frames.slowTotal}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: WowDesignTokens.space12,
                    runSpacing: WowDesignTokens.space8,
                    children: [
                      FilledButton.tonal(
                        onPressed: !log.enabled || _frames.active
                            ? null
                            : () => _frames.start(
                                View.of(context).display.refreshRate,
                              ),
                        child: Text(ht('hOpsRecordFrames')),
                      ),
                      TextButton(
                        onPressed: _frames.active ? _frames.stop : null,
                        child: Text(ht('hOpsStopFrames')),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          SettingsGroup(
            '',
            children: [
              ExpansionTile(
                leading: const Icon(Icons.layers_outlined, size: 20),
                title: Text(ht('hSettingsVersions')),
                onExpansionChanged: (open) {
                  if (open && !_versionsStarted) _loadVersions();
                },
                children: [
                  if (_versionsLoading) const LinearProgressIndicator(),
                  SettingsValueRow('SDK', pluginSdkVersion),
                  if (_versionsError case final error?)
                    SourceFailure(error, retry: _loadVersions),
                  for (final version in (_versions ?? {}).entries)
                    SettingsValueRow(version.key, version.value),
                ],
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: WowDesignTokens.space12),
            child: Wrap(
              spacing: WowDesignTokens.space8,
              runSpacing: WowDesignTokens.space8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  onPressed: _busy || !hasData ? null : () => _perform(_export),
                  label: Text(ht('hOpsExport')),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: hasData ? tokens.danger : null,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: _busy || !hasData ? null : _confirmClear,
                  label: Text(ht('hOpsClear')),
                ),
              ],
            ),
          ),
          if (log.events.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: WowDesignTokens.space12),
              child: Wrap(
                spacing: WowDesignTokens.space8,
                runSpacing: WowDesignTokens.space4,
                children: [
                  ChoiceChip(
                    label: Text(ht('hAll400')),
                    selected: _outcome == null,
                    onSelected: (_) => setState(() => _outcome = null),
                  ),
                  for (final outcome in [
                    DiagnosticOutcome.success,
                    DiagnosticOutcome.network,
                    DiagnosticOutcome.cancelled,
                  ])
                    ChoiceChip(
                      label: Text(outcome.name),
                      selected: _outcome == outcome,
                      onSelected: (_) => setState(
                        () => _outcome = _outcome == outcome ? null : outcome,
                      ),
                    ),
                ],
              ),
            ),
          if (events.isEmpty)
            WowEmptyState(
              icon: Icons.developer_mode_outlined,
              title: ht('hOpsEmpty'),
            )
          else
            SettingsGroup(
              ht('hOpsDiagnosticSummary'),
              children: [
                for (final event in events.reversed)
                  ListTile(
                    leading: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _outcomeColor(tokens, event.outcome),
                        shape: BoxShape.circle,
                      ),
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            event.operation,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: WowDesignTokens.space8),
                        Text(
                          '${HostStrings.number(event.elapsedMs)} ms',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: WowDesignTokens.space2),
                        Wrap(
                          spacing: WowDesignTokens.space4,
                          runSpacing: WowDesignTokens.space2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            WowStatusBadge(
                              label: event.outcome.name,
                              color: _outcomeColor(tokens, event.outcome),
                            ),
                            WowStatusBadge(
                              label: event.phase.name,
                              color: tokens.muted,
                            ),
                            if (event.cacheHit)
                              WowStatusBadge(
                                label: ht('hOpsCacheHit'),
                                color: tokens.accent,
                              ),
                            if (event.errorCode != null)
                              WowStatusBadge(
                                label: event.errorCode!,
                                color: tokens.danger,
                              ),
                          ],
                        ),
                        const SizedBox(height: WowDesignTokens.space4),
                        Text(
                          '${HostStrings.date(event.at)} · #${aliases[event.instance]} · ${ht('hOpsInteraction')} ${event.interaction}${event.cancellationReason == null ? '' : ' · ${event.cancellationReason}'}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    onTap: () =>
                        _inspectEvent(context, event, aliases[event.instance]!),
                  ),
              ],
            ),
        ],
      );
    },
  );
}
