import 'settings_location.dart';
import 'settings_search_catalog.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../core/host_strings.dart';
import '../../core/host_diagnostics.dart';
import '../../core/diagnostic_summary.dart';
import '../../core/diagnostic_frames.dart';
import '../../plugins/source_registry.dart';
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
    await const MethodChannel(
      'io.wowgallery.wowgallery/local_storage',
    ).invokeMethod<bool>('exportSettings', {
      'json': const JsonEncoder.withIndent('  ').convert(report),
      'name': 'wowgallery-diagnostics.json',
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.registry.diagnostics, _frames]),
    builder: (context, _) {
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
      return SettingsPageBody(
        children: [
          SettingAnchor(
            'app.diagnostics',
            child: SwitchListTile(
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
          ListTile(
            title: Text(ht('hOpsDiagnosticSummary')),
            subtitle: Text(
              '${ht('hOpsSamples')}: ${summary.samples} · ${ht('hOpsFailed')}: ${summary.failed} · ${ht('hOpsCancelled')}: ${summary.cancelled} · ${ht('hOpsCacheHit')}: ${summary.cacheHits}\np50 ${summary.p50} ms · p95 ${summary.p95} ms',
            ),
          ),
          ExpansionTile(
            title: Text(ht('hSettingsFilters')),
            children: [
              DropdownButtonFormField<String>(
                key: ValueKey((
                  'diagnostic-instance',
                  _instance,
                  aliases.keys.join(),
                )),
                initialValue: aliases.containsKey(_instance) ? _instance : '',
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: ht('hOpsDiagnosticSource'),
                ),
                items: [
                  DropdownMenuItem(value: '', child: Text(ht('hAll400'))),
                  for (final e in aliases.entries)
                    DropdownMenuItem(value: e.key, child: Text('#${e.value}')),
                ],
                onChanged: (v) =>
                    setState(() => _instance = v == '' ? null : v),
              ),
              DropdownButtonFormField<String>(
                key: ValueKey((
                  'diagnostic-operation',
                  _operation,
                  operations.join(),
                )),
                initialValue: operations.contains(_operation) ? _operation : '',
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
              DropdownButtonFormField<DiagnosticOutcome?>(
                initialValue: _outcome,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: ht('hOpsDiagnosticOutcome'),
                ),
                items: [
                  DropdownMenuItem(value: null, child: Text(ht('hAll400'))),
                  for (final outcome in DiagnosticOutcome.values)
                    DropdownMenuItem(value: outcome, child: Text(outcome.name)),
                ],
                onChanged: (v) => setState(() => _outcome = v),
              ),
            ],
          ),
          ExpansionTile(
            title: Text(ht('hOpsFrameCapture')),
            subtitle: Text('${ht('hOpsSamples')}: ${_frames.frames.length}'),
            children: [
              ListTile(
                title: Text(
                  '${_frames.refreshRate.toStringAsFixed(1)} Hz · UI ${_frames.slowBuild} · Raster ${_frames.slowRaster} · total ${_frames.slowTotal}',
                ),
              ),
              Wrap(
                spacing: 12,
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
          ExpansionTile(
            title: Text(ht('hSettingsVersions')),
            onExpansionChanged: (open) {
              if (open && !_versionsStarted) _loadVersions();
            },
            children: [
              if (_versionsLoading) const LinearProgressIndicator(),
              ListTile(title: Text(ht('hSourceSdk302', [pluginSdkVersion]))),
              if (_versionsError case final error?)
                SourceFailure(error, retry: _loadVersions),
              for (final version in (_versions ?? {}).entries)
                ListTile(
                  title: Text(version.key),
                  subtitle: Text(version.value),
                ),
            ],
          ),
          Wrap(
            spacing: 12,
            children: [
              FilledButton.tonal(
                onPressed:
                    _busy || (log.events.isEmpty && _frames.frames.isEmpty)
                    ? null
                    : () => _perform(_export),
                child: Text(ht('hOpsExport')),
              ),
              TextButton(
                onPressed:
                    _busy || (log.events.isEmpty && _frames.frames.isEmpty)
                    ? null
                    : () {
                        log.clear();
                        _frames.clear();
                      },
                child: Text(ht('hOpsClear')),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (log.events.isEmpty) ListTile(title: Text(ht('hOpsEmpty'))),
          for (final event in events.reversed)
            ListTile(
              title: Text(
                '${event.phase.name} · ${event.operation} · ${event.outcome.name}${event.errorCode == null ? '' : ' · ${event.errorCode}'}${event.cancellationReason == null ? '' : ' · ${event.cancellationReason}'}',
              ),
              subtitle: Text(
                '${HostStrings.date(event.at)} · #${aliases[event.instance]} · ${ht('hOpsInteraction')} ${event.interaction} · ${HostStrings.number(event.elapsedMs)} ms${event.cacheHit ? ' · ${ht('hOpsCacheHit')}' : ''}',
              ),
            ),
        ],
      );
    },
  );
}
