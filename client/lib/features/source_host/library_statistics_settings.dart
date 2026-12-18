import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../core/local_snapshot.dart';
import 'local_snapshot_view.dart';
import '../../library/library_statistics.dart';
import '../../plugins/reader_progress.dart';
import '../../plugins/source_registry.dart';
import 'diagnostics_settings.dart';
import 'settings_template.dart';
import 'settings_summary.dart';
import 'source_identity_icon.dart';
import 'source_widgets.dart';
import 'source_download_screen.dart' show downloadStatus;
import 'storage_ledger_settings.dart';
import 'local_favorites_screen.dart';
import '../../library/library_list_query.dart';

class LibraryStatisticsSettings extends ConsumerStatefulWidget {
  const LibraryStatisticsSettings({super.key});
  @override
  ConsumerState<LibraryStatisticsSettings> createState() =>
      _LibraryStatisticsSettingsState();
}

class _LibraryStatisticsSettingsState
    extends ConsumerState<LibraryStatisticsSettings>
    with LocalSnapshotLifecycle<LibraryStatisticsSettings> {
  late final _data = LocalSnapshot<LibraryStatistics>(_load);
  @override
  List<LocalSnapshot> get localSnapshots => [_data];
  @override
  void initState() {
    super.initState();
    _data.refresh();
  }

  Future<LibraryStatistics> _load(MeasurementToken token) async {
    final registry = await ref.read(sourceRegistryProvider.future);
    token.check();
    final db = await registry.hostDatabase;
    token.check();
    return db.libraryStatistics();
  }

  void _openLibrary(LibraryListQuery query) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LocalFavoritesScreen(initialQuery: query),
    ),
  );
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

  Widget _distribution(
    BuildContext context,
    String label,
    int count,
    int total,
    LibraryListQuery query, {
    Widget? leading,
  }) {
    final theme = Theme.of(context);
    final fraction = total == 0 ? 0.0 : (count / total).clamp(0.0, 1.0);
    final pct = (fraction * 100).round();
    return ListTile(
      leading: leading,
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            child: LinearProgressIndicator(
              minHeight: 6,
              value: fraction,
              semanticsLabel: label,
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${HostStrings.number(count)} ($pct%)',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, size: 18),
        ],
      ),
      onTap: () => _openLibrary(query),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(ht('hSettingsStatisticsTitle')),
      actions: [
        SettingsHelpAction([
          ht('hOpsLocalOnly'),
          ht('hOpsDistributionHint'),
          ht('hOpsRuntimeHint'),
        ]),
      ],
    ),
    body: LocalSnapshotView<LibraryStatistics>(
      snapshot: _data,
      builder: (context, data) {
        final registry = ref.watch(sourceRegistryProvider).asData?.value;
        final totalWorks = data.totals[LibraryMetric.works] ?? 0;
        final sortedInstances = data.byInstance.entries.toList()
          ..sort(
            (a, b) => (b.value[LibraryMetric.works] ?? 0).compareTo(
              a.value[LibraryMetric.works] ?? 0,
            ),
          );
        final sortedCategories = data.categoryWorks.entries.toList()
          ..sort((a, b) => b.value.works.compareTo(a.value.works));
        return SettingsPageBody(
          onRefresh: _data.refresh,
          children: [
            SettingsMetrics([
              for (final metric in [
                LibraryMetric.works,
                LibraryMetric.creators,
                LibraryMetric.media,
                LibraryMetric.starred,
              ])
                (
                  label: libraryMetricLabel(metric),
                  value: HostStrings.number(data.totals[metric] ?? 0),
                  onTap: metric == LibraryMetric.works
                      ? () => _openLibrary(LibraryListQuery())
                      : metric == LibraryMetric.starred
                      ? () => _openLibrary(
                          LibraryListQuery(starred: LibraryStarFilter.include),
                        )
                      : null,
                ),
            ]),
            if (sortedInstances.isNotEmpty)
              _sectionCard(
                context,
                child: SettingsGroup(
                  ht('hOpsSourceDistribution'),
                  children: [
                    for (final scope in sortedInstances)
                      _distribution(
                        context,
                        registry?.store.metadata(scope.key)?.name ?? scope.key,
                        scope.value[LibraryMetric.works] ?? 0,
                        totalWorks,
                        LibraryListQuery(instanceId: scope.key),
                        leading: SourceIdentityIcon(scope.key),
                      ),
                  ],
                ),
              ),
            if (sortedCategories.isNotEmpty)
              _sectionCard(
                context,
                child: SettingsGroup(
                  ht('hOpsCategoryDistribution'),
                  children: [
                    for (final category in sortedCategories)
                      _distribution(
                        context,
                        category.value.name,
                        category.value.works,
                        totalWorks,
                        LibraryListQuery(categories: {category.key}),
                        leading: const Icon(Icons.folder_outlined, size: 20),
                      ),
                  ],
                ),
              ),
            if (data.downloadStates.isNotEmpty)
              _sectionCard(
                context,
                child: SettingsGroup(
                  ht('hOpsDownloads'),
                  children: [
                    for (final state in data.downloadStates.entries)
                      SettingsValueRow(
                        downloadStatus(state.key),
                        HostStrings.number(state.value),
                      ),
                  ],
                ),
              ),
            _sectionCard(
              context,
              child: ExpansionTile(
                key: const PageStorageKey('library-details'),
                leading: const Icon(Icons.analytics_outlined, size: 20),
                title: Text(ht('hSettingsDetails')),
                children: [
                  for (final metric in LibraryMetric.values.where(
                    (m) => ![
                      LibraryMetric.works,
                      LibraryMetric.creators,
                      LibraryMetric.media,
                      LibraryMetric.starred,
                    ].contains(m),
                  ))
                    SettingsValueRow(
                      libraryMetricLabel(metric),
                      HostStrings.number(data.totals[metric] ?? 0),
                    ),
                  for (final scope in sortedInstances)
                    ExpansionTile(
                      key: PageStorageKey('library-instance/${scope.key}'),
                      leading: SourceIdentityIcon(scope.key),
                      title: Text(
                        registry?.store.metadata(scope.key)?.name ?? scope.key,
                      ),
                      children: [
                        for (final metric in LibraryMetric.values)
                          SettingsValueRow(
                            libraryMetricLabel(metric),
                            HostStrings.number(scope.value[metric] ?? 0),
                            onTap:
                                metric == LibraryMetric.works ||
                                    metric == LibraryMetric.starred
                                ? () => _openLibrary(
                                    LibraryListQuery(
                                      instanceId: scope.key,
                                      starred: metric == LibraryMetric.starred
                                          ? LibraryStarFilter.include
                                          : LibraryStarFilter.ignore,
                                    ),
                                  )
                                : null,
                          ),
                      ],
                    ),
                ],
              ),
            ),
            _sectionCard(
              context,
              child: ExpansionTile(
                leading: const Icon(Icons.monitor_heart_outlined, size: 20),
                title: Text(ht('hSettingsRuntime')),
                children: [
                  if (registry != null)
                    ListenableBuilder(
                      listenable: registry.diagnostics,
                      builder: (context, _) => SettingsValueRow(
                        ht('hOpsEvents'),
                        HostStrings.number(registry.diagnostics.events.length),
                      ),
                    ),
                  ListTile(
                    title: Text(ht('hOpsDiagnostics')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DiagnosticsSettings(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

class LocalActivitySnapshot {
  const LocalActivitySnapshot(this.history, this.positions);
  final PersonalHistorySummary history;
  final List<
    ({
      String instance,
      String work,
      int index,
      double fraction,
      DateTime savedAt,
    })
  >
  positions;
  static Future<LocalActivitySnapshot> load(
    SourceRegistry registry, {
    void Function()? check,
  }) async {
    check?.call();
    final contexts = <String, String>{};
    final accounts = <String, String>{};
    for (final source in registry.store.instances) {
      check?.call();
      if (!source.enabled ||
          !registry.packages.isEnabled(source.pluginId) ||
          registry.accountNeedsLogin(source.id) ||
          registry.accountAccessFailure(source.id) != null) {
        continue;
      }
      final declaration = registry.cachedDescription(source.id);
      if (declaration == null) continue;
      contexts[source.id] = registry.browseSessionContext(source.id);
      final account = await registry.readerAccount(source.id, declaration);
      check?.call();
      if (account != null) accounts[source.id] = account;
    }
    check?.call();
    final db = await registry.hostDatabase;
    check?.call();
    final history = await db.personalHistory(accounts.keys.toSet());
    check?.call();
    if (contexts.entries.any(
      (e) => registry.browseSessionContext(e.key) != e.value,
    )) {
      throw StateError('Activity context changed');
    }
    return LocalActivitySnapshot(
      history,
      ReaderProgressStore(registry.store.preferences).recent(accounts),
    );
  }
}

class PersonalStatisticsSettings extends ConsumerWidget {
  const PersonalStatisticsSettings({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: Text(ht('hSettingsActivityTitle')),
      actions: [
        SettingsHelpAction([
          ht('hOpsActivityHint'),
          ht('hOpsProgressStorageHint'),
        ]),
      ],
    ),
    body: ref
        .watch(sourceRegistryProvider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => SourceFailure(e),
          data: (registry) => _PersonalStatisticsBody(registry),
        ),
  );
}

class _PersonalStatisticsBody extends StatefulWidget {
  const _PersonalStatisticsBody(this.registry);
  final SourceRegistry registry;
  @override
  State<_PersonalStatisticsBody> createState() =>
      _PersonalStatisticsBodyState();
}

class _PersonalStatisticsBodyState extends State<_PersonalStatisticsBody>
    with LocalSnapshotLifecycle<_PersonalStatisticsBody> {
  late final _data = LocalSnapshot<LocalActivitySnapshot>((token) async {
    token.check();
    final value = await LocalActivitySnapshot.load(
      widget.registry,
      check: token.check,
    );
    token.check();
    return value;
  });
  late String _context;
  String _contextSignature() => jsonEncode([
    widget.registry.gallery.historyClearVersion,
    for (final source in widget.registry.store.instances)
      [
        source.id,
        widget.registry.browseSessionContext(source.id),
        widget.registry.accountNeedsLogin(source.id),
        widget.registry.accountAccessFailure(source.id) != null,
        widget.registry.cachedDescription(source.id) != null,
      ],
  ]);
  @override
  List<LocalSnapshot> get localSnapshots => [_data];
  @override
  void initState() {
    super.initState();
    _context = _contextSignature();
    widget.registry.store.addListener(_invalidate);
    widget.registry.gallery.addListener(_invalidate);
    _data.refresh();
  }

  Future<void> _refresh() {
    if (mounted && snapshotPageActive) return _data.refresh();
    return Future.value();
  }

  void _invalidate() {
    final context = _contextSignature();
    if (_context != context) {
      _context = context;
      _data.invalidate();
    }
    _data.markChanged();
    _refresh();
  }

  @override
  void dispose() {
    widget.registry.store.removeListener(_invalidate);
    widget.registry.gallery.removeListener(_invalidate);
    super.dispose();
  }

  void _open(String instance, String work) {
    final source = widget.registry.store.metadata(instance);
    if (source == null ||
        !source.enabled ||
        widget.registry.accountNeedsLogin(instance) ||
        widget.registry.cachedDescription(instance) == null) {
      return;
    }
    context.push(
      '/sources/${Uri.encodeComponent(instance)}/works/${Uri.encodeComponent(work)}',
    );
  }

  Widget _activityCard(BuildContext context, {required Widget child}) {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isZh = HostStrings.locale.languageCode == 'zh';
    return SettingsPageBody(
      onRefresh: _refresh,
      children: [
        LocalSnapshotView<LocalActivitySnapshot>(
          snapshot: _data,
          expand: false,
          builder: (context, data) {
            final maxDaily = data.history.dates.values.fold<int>(
              0,
              (prev, v) => math.max(prev, v),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsMetrics([
                  (
                    label: ht('hOpsHistory'),
                    value: HostStrings.number(data.history.works),
                    onTap: null,
                  ),
                  (
                    label: isZh ? '阅读/观看进度' : 'Saved progress',
                    value: HostStrings.number(data.positions.length),
                    onTap: null,
                  ),
                ]),
                _activityCard(
                  context,
                  child: ExpansionTile(
                    initiallyExpanded: data.history.dates.isNotEmpty,
                    leading: const Icon(
                      Icons.calendar_today_outlined,
                      size: 18,
                    ),
                    title: Text(ht('hOpsLastVisits')),
                    children: [
                      if (data.history.dates.isEmpty)
                        ListTile(title: Text(ht('hOpsEmpty'))),
                      for (final day in data.history.dates.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 92,
                                child: Text(
                                  HostStrings.dateValue(day.key),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.pillRadius,
                                  ),
                                  child: LinearProgressIndicator(
                                    minHeight: 7,
                                    value: maxDaily == 0
                                        ? 0
                                        : (day.value / maxDaily).clamp(0, 1),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                HostStrings.number(day.value),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (data.history.dates.isNotEmpty)
                        const SizedBox(height: 6),
                    ],
                  ),
                ),
                _activityCard(
                  context,
                  child: SettingsGroup(
                    ht('hOpsContinue'),
                    children: [
                      if (data.positions.isEmpty)
                        ListTile(title: Text(ht('hOpsEmpty'))),
                      for (final p in data.positions.take(20))
                        ListTile(
                          leading: SourceIdentityIcon(p.instance),
                          title: Text(
                            data.history.recent
                                    .where(
                                      (r) =>
                                          r.instance == p.instance &&
                                          r.work == p.work,
                                    )
                                    .firstOrNull
                                    ?.title ??
                                p.work,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${widget.registry.store.metadata(p.instance)?.name ?? ''} · ${HostStrings.date(p.savedAt)}',
                              ),
                              if (p.fraction > 0) ...[
                                const SizedBox(height: 4),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(
                                    WowDesignTokens.pillRadius,
                                  ),
                                  child: LinearProgressIndicator(
                                    minHeight: 4,
                                    value: p.fraction.clamp(0.0, 1.0),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: () => _open(p.instance, p.work),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
