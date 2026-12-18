import 'dart:math' as math;
import 'settings_location.dart';
import 'settings_search_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/design_tokens.dart';
import '../../core/host_cache.dart';
import '../../core/host_strings.dart';
import '../../core/preference_store.dart';
import '../../core/local_snapshot.dart';
import 'local_snapshot_view.dart';
import '../../library/host_storage_ledger.dart';
import '../../library/library_statistics.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/wow_containers.dart';
import 'cache_settings.dart';
import 'settings_template.dart';
import 'settings_summary.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

Future<CacheClearResult?> reviewCacheCleanup(
  BuildContext context,
  HostCacheManager cache,
  Set<CacheCategory> categories, {
  String? instanceId,
  int? retainBytes,
}) async {
  final preview = await cache.previewClear(
    categories,
    instanceId: instanceId,
    retainBytes: retainBytes,
  );
  if (!context.mounted) return null;
  final accept = await showWowConfirmDialog(
    context: context,
    title: ht('hOpsClearPreview'),
    message:
        '${HostStrings.messages.fileCount(preview.files)} · ${HostStrings.bytes(preview.bytes)}\n${ht('hOpsBudgetHint')}',
    confirmLabel: ht('hOpsClearConfirm'),
    destructive: true,
    confirmEnabled: preview.files > 0,
  );
  return accept == true ? cache.applyPreview(preview) : null;
}

String libraryMetricLabel(LibraryMetric metric) => ht(switch (metric) {
  LibraryMetric.creators => 'hOpsCreators',
  LibraryMetric.accounts => 'hOpsAccounts',
  LibraryMetric.works => 'hOpsWorks',
  LibraryMetric.media => 'hOpsMedia',
  LibraryMetric.starred => 'hOpsStars',
  LibraryMetric.categories => 'hOpsCategories',
  LibraryMetric.downloads => 'hOpsDownloads',
  LibraryMetric.history => 'hOpsHistory',
});

class StorageLedgerSettings extends ConsumerStatefulWidget {
  const StorageLedgerSettings({super.key});
  @override
  ConsumerState<StorageLedgerSettings> createState() =>
      _StorageLedgerSettingsState();
}

typedef StorageSnapshot = ({
  HostStorageLedger ledger,
  LibraryStatistics statistics,
  SourceRegistry registry,
});

class _StorageLedgerSettingsState extends ConsumerState<StorageLedgerSettings>
    with LocalSnapshotLifecycle<StorageLedgerSettings> {
  late final _data = LocalSnapshot<StorageSnapshot>(_load);
  @override
  List<LocalSnapshot> get localSnapshots => [_data];
  String? _instance;
  int? _budget;
  bool _busy = false;
  CacheClearResult? _result;
  @override
  void initState() {
    super.initState();
    _data.refresh();
  }

  Future<StorageSnapshot> _load(MeasurementToken token) async {
    final registry = await ref.read(sourceRegistryProvider.future);
    token.check();
    final db = await registry.hostDatabase;
    token.check();
    final cache = await hostCacheManager;
    final ledger = await HostStorageLedger.measure(
      await getApplicationSupportDirectory(),
      cache,
      db,
      preferences: registry.store.preferences,
      check: token.check,
    );
    token.check();
    final statistics = await db.libraryStatistics();
    token.check();
    _budget = readLocalPreference<int>(
      registry.store.preferences,
      'wowgallery_manual_cache_budget_mib',
    );
    return (ledger: ledger, statistics: statistics, registry: registry);
  }

  Future<void> _cleanup() async {
    setState(() => _busy = true);
    try {
      final cache = await hostCacheManager;
      if (!mounted) return;
      final result = await reviewCacheCleanup(
        context,
        cache,
        CacheCategory.values.toSet(),
        instanceId: _instance,
        retainBytes: _budget == null ? null : _budget! * 1024 * 1024,
      );
      if (mounted && result != null) {
        setState(() {
          _result = result;
          _data.refresh();
        });
      }
    } catch (e) {
      if (mounted) {
        showWowToast(context, sourceError(e), tone: WowToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _sectionCard(BuildContext context, {required Widget child}) {
    final tokens = WowDesignTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: tokens.border),
          borderRadius: BorderRadius.circular(WowDesignTokens.controlRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: child,
        ),
      ),
    );
  }

  Color _areaColor(StorageArea area, bool isDark) => switch (area) {
    StorageArea.database =>
      isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
    StorageArea.creatorMetadata =>
      isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
    StorageArea.workMetadata =>
      isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
    StorageArea.covers =>
      isDark ? const Color(0xFFF472B6) : const Color(0xFFDB2777),
    StorageArea.plugins =>
      isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
    StorageArea.temporary =>
      isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
  };

  IconData _areaIcon(StorageArea area) => switch (area) {
    StorageArea.database => Icons.storage_outlined,
    StorageArea.creatorMetadata => Icons.people_outline,
    StorageArea.workMetadata => Icons.photo_library_outlined,
    StorageArea.covers => Icons.image_outlined,
    StorageArea.plugins => Icons.extension_outlined,
    StorageArea.temporary => Icons.cached_rounded,
  };

  Widget _usage(
    BuildContext context,
    String label,
    CacheUsage value, {
    IconData? icon,
    Color? accent,
    int? totalBytes,
  }) {
    final theme = Theme.of(context);
    final bytes = value.bytes;
    final ratio = totalBytes != null && totalBytes > 0 && bytes != null
        ? (bytes / totalBytes).clamp(0.0, 1.0)
        : null;
    return ListTile(
      leading: icon == null
          ? null
          : Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: (accent ?? theme.colorScheme.primary).withValues(
                  alpha: 0.14,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 18,
                color: accent ?? theme.colorScheme.primary,
              ),
            ),
      title: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 8,
          runSpacing: 2,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(label),
            Text(
              bytes == null
                  ? HostStrings.messages.unknownSize
                  : HostStrings.bytes(bytes),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${HostStrings.messages.fileCount(value.files)}${value.unreadable > 0 ? ' · ${ht('hOpsPartial')}' : ''}',
          ),
          if (ratio != null) ...[
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
              child: LinearProgressIndicator(
                minHeight: 5,
                value: ratio,
                color: accent,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isZh = HostStrings.locale.languageCode == 'zh';
    return Scaffold(
      appBar: AppBar(
        title: Text(ht('hSettingsStorageTitle')),
        actions: [
          SettingsHelpAction([
            ht('hOpsStorageHint'),
            ht('hOpsStorageAttributionHint'),
            ht('hOpsSavedReferenceHint'),
            ht('hOpsProgressStorageHint'),
          ]),
        ],
      ),
      body: LocalSnapshotView<StorageSnapshot>(
        snapshot: _data,
        builder: (context, data) {
          final ledger = data.ledger;
          final ids = {
            ...data.registry.store.instances.map((s) => s.id),
            ...data.statistics.byInstance.keys,
            ...ledger.cacheByInstance.keys.whereType<String>(),
            ...ledger.coversByInstance.keys.whereType<String>(),
            ...ledger.saved.byInstance.keys.whereType<String>(),
            ...ledger.progressCounts.keys,
          };
          String name(String id) =>
              data.registry.store.metadata(id)?.name ?? id;
          final plugins = <String, List<String>>{};
          for (final id in ids) {
            (plugins[data.registry.store.metadata(id)?.pluginId ?? ''] ??= [])
                .add(id);
          }
          final metrics = _instance == null
              ? data.statistics.totals
              : data.statistics.byInstance[_instance] ?? {};
          final totalPhysicalBytes = StorageArea.values.fold<int>(
            0,
            (sum, area) => sum + (ledger.physical[area]?.bytes ?? 0),
          );
          final totalPhysicalFiles = StorageArea.values.fold<int>(
            0,
            (sum, area) => sum + (ledger.physical[area]?.files ?? 0),
          );
          final scopedBytes = _instance == null
              ? totalPhysicalBytes
              : (ledger.coversFor(_instance!).bytes ?? 0) +
                    CacheCategory.values.fold<int>(
                      0,
                      (sum, c) =>
                          sum +
                          (ledger.cacheByInstance[_instance]?[c]?.bytes ?? 0),
                    );
          return SettingsPageBody(
            onRefresh: _busy ? null : _data.refresh,
            children: [
              _sectionCard(
                context,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _instance == null
                            ? (isZh ? '本地总存储占用' : 'Total local storage')
                            : '${name(_instance!)} · ${isZh ? '实例占用' : 'Instance storage'}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        children: [
                          Text(
                            HostStrings.bytes(scopedBytes),
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (_instance == null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                HostStrings.messages.fileCount(
                                  totalPhysicalFiles,
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (_instance == null && totalPhysicalBytes > 0) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            WowDesignTokens.pillRadius,
                          ),
                          child: SizedBox(
                            height: 10,
                            child: Row(
                              children: [
                                for (final area in StorageArea.values)
                                  if ((ledger.physical[area]?.bytes ?? 0) > 0)
                                    Expanded(
                                      flex: math.max(
                                        1,
                                        ((ledger.physical[area]!.bytes! *
                                                1000) ~/
                                            totalPhysicalBytes),
                                      ),
                                      child: ColoredBox(
                                        color: _areaColor(area, isDark),
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      DropdownButtonFormField<String>(
                        key: ValueKey(_instance),
                        isExpanded: true,
                        initialValue: _instance ?? '',
                        decoration: InputDecoration(
                          labelText: isZh ? '统计范围' : 'Scope',
                          isDense: true,
                        ),
                        items: [
                          DropdownMenuItem(
                            value: '',
                            child: Text(ht('hAll400')),
                          ),
                          for (final id in ids)
                            DropdownMenuItem(value: id, child: Text(name(id))),
                        ],
                        onChanged: _busy
                            ? null
                            : (v) => setState(
                                () => _instance = v == '' ? null : v,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              _sectionCard(
                context,
                child: Column(
                  children: [
                    if (_instance == null)
                      for (final area in StorageArea.values)
                        _usage(
                          context,
                          ht(switch (area) {
                            StorageArea.database => 'hOpsDatabase',
                            StorageArea.creatorMetadata => 'hOpsCreatorFiles',
                            StorageArea.workMetadata => 'hOpsWorkFiles',
                            StorageArea.covers => 'hOpsCovers',
                            StorageArea.plugins => 'hOpsPlugins',
                            StorageArea.temporary => 'hOpsTemporary',
                          }),
                          ledger.physical[area]!,
                          icon: _areaIcon(area),
                          accent: _areaColor(area, isDark),
                          totalBytes: totalPhysicalBytes,
                        ),
                    if (_instance != null) ...[
                      _usage(
                        context,
                        ht('hOpsCovers'),
                        ledger.coversFor(_instance!),
                        icon: Icons.image_outlined,
                        accent: _areaColor(StorageArea.covers, isDark),
                        totalBytes: scopedBytes,
                      ),
                      for (final c in CacheCategory.values)
                        _usage(
                          context,
                          c == CacheCategory.browsing
                              ? HostStrings.messages.browseTemp
                              : HostStrings.messages.exportsTemp,
                          ledger.cacheByInstance[_instance]?[c] ??
                              const CacheUsage(0, 0),
                          icon: Icons.cached_rounded,
                          accent: _areaColor(StorageArea.temporary, isDark),
                          totalBytes: scopedBytes,
                        ),
                    ],
                  ],
                ),
              ),
              _sectionCard(
                context,
                child: ExpansionTile(
                  key: const PageStorageKey('storage-attribution'),
                  leading: const Icon(
                    Icons.pie_chart_outline_rounded,
                    size: 20,
                  ),
                  title: Text(ht('hSettingsAttribution')),
                  children: [
                    if (_instance == null) ...[
                      for (final ownership in CoverOwnership.values)
                        _usage(
                          context,
                          '${ht(ownership == CoverOwnership.shared ? 'hOpsShared' : 'hOpsUnattributed')} · ${ht('hOpsCovers')}',
                          ledger.coverAttribution[ownership] ??
                              const CacheUsage(0, 0),
                        ),
                      for (final c in CacheCategory.values)
                        _usage(
                          context,
                          '${ht('hOpsUnknown')} · ${c == CacheCategory.browsing ? HostStrings.messages.browseTemp : HostStrings.messages.exportsTemp}',
                          ledger.cacheByInstance[null]?[c] ??
                              const CacheUsage(0, 0),
                        ),
                      ListTile(
                        title: Text(ht('hOpsMissingCovers')),
                        subtitle: Text(
                          ledger.missingCovers == null
                              ? ht('hOpsUnknownCount')
                              : HostStrings.number(ledger.missingCovers!),
                        ),
                      ),
                    ],
                    if (!ledger.attributionReadable)
                      ListTile(subtitle: Text(ht('hOpsPartial'))),
                    _usage(
                      context,
                      ht('hOpsSavedReferences'),
                      _instance == null
                          ? ledger.saved.total
                          : ledger.saved.byInstance[_instance] ??
                                const CacheUsage(0, 0),
                    ),
                    if (_instance == null)
                      _usage(
                        context,
                        '${ht('hOpsShared')} · ${ht('hOpsSavedReferences')}',
                        ledger.saved.byInstance[null] ?? const CacheUsage(0, 0),
                      ),
                    ListTile(
                      title: Text(ht('hBrowseReaderRemember')),
                      subtitle: Text(
                        HostStrings.number(
                          _instance == null
                              ? ledger.progressCounts.values.fold<int>(
                                  0,
                                  (a, b) => a + b,
                                )
                              : ledger.progressCounts[_instance] ?? 0,
                        ),
                      ),
                    ),
                    SettingsGroup(
                      ht('hOpsLogical'),
                      children: [
                        for (final metric in LibraryMetric.values)
                          SettingsValueRow(
                            libraryMetricLabel(metric),
                            HostStrings.number(metrics[metric] ?? 0),
                          ),
                      ],
                    ),
                    if (_instance == null)
                      SettingsGroup(
                        ht('hOpsByPlugin'),
                        children: [
                          for (final plugin in plugins.entries)
                            ExpansionTile(
                              key: PageStorageKey(
                                'storage-plugin/${plugin.key}',
                              ),
                              title: Text(
                                plugin.key.isEmpty
                                    ? ht('hOpsMissingInstance')
                                    : plugin.key,
                              ),
                              children: [
                                for (final id in plugin.value)
                                  ExpansionTile(
                                    key: PageStorageKey('storage-instance/$id'),
                                    leading: SourceIdentityIcon(id),
                                    title: Text(name(id)),
                                    children: [
                                      _usage(
                                        context,
                                        ht('hOpsCovers'),
                                        ledger.coversFor(id),
                                      ),
                                      for (final c in CacheCategory.values)
                                        _usage(
                                          context,
                                          c == CacheCategory.browsing
                                              ? HostStrings.messages.browseTemp
                                              : HostStrings
                                                    .messages
                                                    .exportsTemp,
                                          ledger.cacheByInstance[id]?[c] ??
                                              const CacheUsage(0, 0),
                                        ),
                                      _usage(
                                        context,
                                        ht('hOpsSavedReferences'),
                                        ledger.saved.byInstance[id] ??
                                            const CacheUsage(0, 0),
                                      ),
                                      for (final metric in LibraryMetric.values)
                                        ListTile(
                                          title: Text(
                                            '${ht('hOpsLogical')} · ${libraryMetricLabel(metric)}',
                                          ),
                                          subtitle: Text(
                                            HostStrings.number(
                                              data
                                                      .statistics
                                                      .byInstance[id]?[metric] ??
                                                  0,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              _sectionCard(
                context,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SettingsGroup(
                    ht('hSettingsCleanup'),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: SettingAnchor(
                          'app.cacheBudget',
                          child: DropdownButtonFormField<int>(
                            isExpanded: true,
                            initialValue:
                                const [128, 256, 512, 1024].contains(_budget)
                                ? _budget
                                : 0,
                            decoration: InputDecoration(
                              labelText: hostSettingTitle('app.cacheBudget'),
                            ),
                            items: [
                              DropdownMenuItem(
                                value: 0,
                                child: Text(ht('hOpsBudgetOff')),
                              ),
                              for (final n in [128, 256, 512, 1024])
                                DropdownMenuItem(
                                  value: n,
                                  child: Text(
                                    HostStrings.bytes(n * 1024 * 1024),
                                  ),
                                ),
                            ],
                            onChanged: _busy
                                ? null
                                : (v) async {
                                    try {
                                      await commitLocalPreference(
                                        data.registry.store.preferences,
                                        'wowgallery_manual_cache_budget_mib',
                                        v ?? 0,
                                      );
                                      if (mounted) {
                                        setState(
                                          () => _budget = v == 0 ? null : v,
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        showWowToast(
                                          context,
                                          sourceError(e),
                                          tone: WowToastTone.error,
                                        );
                                      }
                                    }
                                  },
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.tonalIcon(
                            onPressed: _busy ? null : _cleanup,
                            icon: const Icon(
                              Icons.cleaning_services_outlined,
                              size: 18,
                            ),
                            label: Text(ht('hOpsPreviewClear')),
                          ),
                        ),
                      ),
                      if (_busy)
                        const Padding(
                          padding: EdgeInsets.only(top: 10),
                          child: LinearProgressIndicator(),
                        ),
                      if (_result case final r?)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                          child: Text(
                            HostStrings.messages.cacheResults(
                              HostStrings.bytes(r.deletedBytes),
                              r.skipped,
                              r.failures.length,
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              _sectionCard(
                context,
                child: ListTile(
                  leading: const Icon(Icons.folder_special_outlined, size: 20),
                  title: Text(ht('hOpsSavedMediaLink')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const CacheSettings(),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
