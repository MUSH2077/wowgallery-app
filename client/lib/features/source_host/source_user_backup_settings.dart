import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/plugin_runtime.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_user_backup.dart';
import 'settings_template.dart';
import '../../shared/widgets/wow_toast.dart';

class SourceUserBackupSettings extends ConsumerStatefulWidget {
  const SourceUserBackupSettings(this.registry, this.instanceId, {super.key});

  final SourceRegistry registry;
  final String instanceId;

  @override
  ConsumerState<SourceUserBackupSettings> createState() =>
      _SourceUserBackupSettingsState();
}

class _SourceUserBackupSettingsState
    extends ConsumerState<SourceUserBackupSettings> {
  static const _storage = MethodChannel(
    'io.wowgallery.wowgallery/local_storage',
  );
  late final SourceUserBackup _backup;
  Future<Map<String, dynamic>?>? _snapshot;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _backup = ref.read(sourceUserBackupProvider(widget.registry));
    _snapshot = _backup.snapshot(widget.instanceId);
    _backup.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (!_backup.running(widget.instanceId)) {
        _snapshot = _backup.snapshot(widget.instanceId);
      }
    });
  }

  @override
  void dispose() {
    _backup.removeListener(_changed);
    super.dispose();
  }

  Future<void> _perform(
    Future<void> Function() action, {
    bool lockPage = true,
  }) async {
    if (lockPage) setState(() => _saving = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        showWowToast(
          context,
          ht('hSourceUserBackupFailed'),
          tone: WowToastTone.error,
        );
      }
    } finally {
      if (mounted && lockPage) setState(() => _saving = false);
    }
  }

  Future<void> _editScope() async {
    final id = widget.instanceId;
    final result =
        await showWowFormSheet<
          ({String context, SourceBackupSelection? selection})
        >(context: context, builder: (_) => _BackupScopeSheet(_backup, id));
    if (!mounted || result == null) return;
    await _perform(
      () => _backup.setSelection(id, result.selection, context: result.context),
    );
  }

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    final id = widget.instanceId;
    final enabled = _backup.enabled(id);
    final running = _backup.running(id);
    final progress = _backup.progress(id);
    final frequencyLabels = {
      for (final frequency in SourceBackupFrequency.values)
        frequency: ht(switch (frequency) {
          SourceBackupFrequency.daily => 'hSourceUserBackupDaily',
          SourceBackupFrequency.everyThreeDays =>
            'hSourceUserBackupEveryThreeDays',
          SourceBackupFrequency.weekly => 'hSourceUserBackupWeekly',
          SourceBackupFrequency.everyThirtyDays =>
            'hSourceUserBackupEveryThirtyDays',
        }),
    };
    return SettingsPageBody(
      children: [
        SettingsGroup(
          ht('hSourceUserBackup'),
          children: [
            SwitchListTile(
              title: Text(ht('hSourceUserBackupAutomatic')),
              subtitle: Text(ht('hSourceUserBackupAutomaticHint')),
              value: enabled,
              onChanged: _saving
                  ? null
                  : (value) => _perform(() => _backup.setEnabled(id, value)),
            ),
            SettingsChoiceTile<SourceBackupFrequency>(
              title: ht('hSourceUserBackupFrequency'),
              value: _backup.frequency(id),
              options: frequencyLabels,
              enabled: !_saving,
              onChanged: (frequency) =>
                  _perform(() => _backup.setFrequency(id, frequency)),
            ),
            ListTile(
              leading: const Icon(Icons.checklist_rtl_outlined),
              title: Text(ht('hSourceUserBackupScope')),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              enabled: !running && !_saving,
              onTap: _editScope,
            ),
          ],
        ),
        if (progress != null)
          WowSurfaceCard(
            margin: const EdgeInsets.only(bottom: WowDesignTokens.space16),
            padding: const EdgeInsets.symmetric(
              horizontal: WowDesignTokens.space12,
              vertical: WowDesignTokens.space8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: WowDesignTokens.space4,
                  ),
                  title: Text(
                    ht(switch (progress.phase) {
                      SourceUserBackupPhase.preparing =>
                        'hSourceUserBackupPreparing',
                      SourceUserBackupPhase.checkingAccount =>
                        'hSourceUserBackupCheckingAccount',
                      SourceUserBackupPhase.findingLists =>
                        'hSourceUserBackupFindingLists',
                      SourceUserBackupPhase.readingFavorites =>
                        'hSourceUserBackupReadingFavorites',
                      SourceUserBackupPhase.readingFollows =>
                        'hSourceUserBackupReadingFollows',
                      SourceUserBackupPhase.readingLikes =>
                        'hSourceUserBackupReadingLikes',
                      SourceUserBackupPhase.readingSubscriptions =>
                        'hSourceUserBackupReadingSubscriptions',
                      SourceUserBackupPhase.readingProfile =>
                        'hSourceUserBackupReadingProfile',
                      SourceUserBackupPhase.waitingToSave =>
                        'hSourceUserBackupWaitingToSave',
                      SourceUserBackupPhase.saving => 'hSourceUserBackupSaving',
                    }),
                  ),
                  subtitle: Text(
                    ht('hSourceUserBackupPagesRead', [progress.completedPages]),
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  trailing: progress.phase == SourceUserBackupPhase.saving
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: ht('hSourceUserBackupCancel'),
                          onPressed: () => _backup.cancelRefresh(id),
                        ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 0, 4, 6),
                  child: LinearProgressIndicator(),
                ),
              ],
            ),
          ),
        if (_backup.requiresVerification(id))
          SettingsStatusBanner(
            tone: SettingsBannerTone.warning,
            message: ht('hSourceUserBackupVerification'),
          )
        else if (_backup.lastFailure(id)?.code == 'timeout')
          SettingsStatusBanner(
            tone: SettingsBannerTone.warning,
            message: ht('hSourceUserBackupTimedOut'),
          )
        else if (_backup.failed(id))
          SettingsStatusBanner(
            tone: SettingsBannerTone.danger,
            message: ht('hSourceUserBackupFailed'),
          ),
        SettingsGroup(
          '',
          children: [
            ListTile(
              leading: const Icon(Icons.refresh),
              title: Text(ht('hSourceUserBackupRun')),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              enabled: enabled && !running && !_saving,
              onTap: () => _perform(() => _backup.refresh(id), lockPage: false),
            ),
            FutureBuilder(
              future: _snapshot,
              builder: (context, snapshot) {
                final data = snapshot.data;
                return ListTile(
                  leading: const Icon(Icons.file_download_outlined),
                  title: Text(ht('hSourceUserBackupExport')),
                  subtitle: Text(
                    data == null
                        ? ht('hSourceUserBackupEmpty')
                        : HostStrings.dateValue(data['createdAt']),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  enabled: data != null && !_saving,
                  onTap: () => _perform(() async {
                    final fresh = await _backup.snapshot(id);
                    if (fresh == null || !mounted) return;
                    final saved = await _storage
                        .invokeMethod<bool>('exportSettings', {
                          'name': 'wowgallery-$id-backup.json',
                          'json': jsonEncode(fresh),
                        });
                    if (context.mounted && saved == true) {
                      showWowToast(
                        context,
                        ht('hCompleted589'),
                        tone: WowToastTone.success,
                      );
                    }
                  }),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _BackupScopeSheet extends StatefulWidget {
  const _BackupScopeSheet(this.backup, this.id);

  final SourceUserBackup backup;
  final String id;

  @override
  State<_BackupScopeSheet> createState() => _BackupScopeSheetState();
}

class _BackupScopeSheetState extends State<_BackupScopeSheet> {
  late Future<SourceBackupOptions> _options;
  SourceBackupSelection _selected = {};
  bool _all = true;

  @override
  void initState() {
    super.initState();
    _options = _load();
  }

  Future<SourceBackupOptions> _load() async {
    final options = await widget.backup.options(widget.id);
    if (mounted) {
      _all = options.selection == null;
      _selected = {
        for (final category in options.categories)
          if (_all || options.selection!.containsKey(category.id))
            category.id: options.selection?[category.id],
      };
    }
    return options;
  }

  String _label(SourceBackupCategory category) {
    final pieces = category.id.split(':');
    final label =
        category.label ??
        ht(switch (category.category) {
          'videoFavorites' => 'hSourceUserBackupVideoFolders',
          'followingCreators' ||
          'followingUsers' => 'hCapabilityFollowingCreators',
          'followingGroups' => 'hSourceUserBackupFollowGroups',
          'bookmarkTags' => 'hSourceUserBackupBookmarkTags',
          'favoriteGroups' => 'hSourceUserBackupFavoriteGroups',
          'likes' => 'hLike521',
          'subscriptions' => 'hSubscriptions177',
          _ => 'hSourceUserBackupFavoriteWorks',
        });
    if (pieces.length == 1) return label;
    final visibility = ht(
      pieces.last == 'private'
          ? 'hSourceUserBackupPrivate'
          : 'hSourceUserBackupPublic',
    );
    return '$label · $visibility';
  }

  Future<void> _editCollections(
    SourceBackupOptions options,
    SourceBackupCategory category,
  ) async {
    final result = await showWowFormSheet<({Set<String>? selected})>(
      context: context,
      builder: (_) => _BackupCollectionsSheet(
        backup: widget.backup,
        instance: widget.id,
        session: options.context,
        category: category.id,
        title: _label(category),
        selected: _selected.containsKey(category.id)
            ? _selected[category.id]
            : const {},
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _all = false;
      if (result.selected?.isEmpty == true) {
        _selected.remove(category.id);
      } else {
        _selected[category.id] = result.selected;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _options,
      builder: (context, snapshot) {
        final options = snapshot.data;
        return WowFormSheet(
          title: ht('hSourceUserBackupScope'),
          maxHeightFraction: .8,
          body: options == null || options.categories.isEmpty
              ? WowAsyncSection(
                  loading: snapshot.connectionState == ConnectionState.waiting,
                  error: snapshot.hasError
                      ? ht('hSourceUserBackupScopeUnavailable')
                      : null,
                  onRetry: () => setState(() => _options = _load()),
                  empty: options?.categories.isEmpty ?? false,
                  emptyMessage: ht('hSourceUserBackupNoCategories'),
                  child: const SizedBox.shrink(),
                )
              : ListView(
                  children: [
                    for (final category in options.categories)
                      CheckboxListTile(
                        key: ValueKey('backup-category:${category.id}'),
                        title: Text(_label(category)),
                        value: !_selected.containsKey(category.id)
                            ? false
                            : _selected[category.id] == null
                            ? true
                            : null,
                        tristate: true,
                        onChanged: (_) => setState(() {
                          _all = false;
                          if (_selected.containsKey(category.id) &&
                              _selected[category.id] == null) {
                            _selected.remove(category.id);
                          } else {
                            _selected[category.id] = null;
                          }
                        }),
                        secondary: category.hasCollections
                            ? IconButton(
                                tooltip: ht(
                                  'hSourceUserBackupChooseCollections',
                                ),
                                onPressed: () =>
                                    _editCollections(options, category),
                                icon: const Icon(Icons.folder_open_outlined),
                              )
                            : null,
                      ),
                  ],
                ),
          footer: options == null || options.categories.isEmpty
              ? null
              : Wrap(
                  spacing: WowDesignTokens.space8,
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _all
                          ? null
                          : () => setState(() {
                              _all = true;
                              _selected = {
                                for (final item in options.categories)
                                  item.id: null,
                              };
                            }),
                      child: Text(ht('hSourceUserBackupSelectAll')),
                    ),
                    FilledButton(
                      onPressed: _selected.isEmpty
                          ? null
                          : () => Navigator.of(context).pop((
                              context: options.context,
                              selection: _all ? null : _selected,
                            )),
                      child: Text(ht('hSave44')),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _BackupCollectionsSheet extends StatefulWidget {
  const _BackupCollectionsSheet({
    required this.backup,
    required this.instance,
    required this.session,
    required this.category,
    required this.title,
    required this.selected,
  });

  final SourceUserBackup backup;
  final String instance, session, category, title;
  final Set<String>? selected;

  @override
  State<_BackupCollectionsSheet> createState() =>
      _BackupCollectionsSheetState();
}

class _BackupCollectionsSheetState extends State<_BackupCollectionsSheet> {
  var _cancellation = PluginCancellation();
  late Future<List<SourceBackupCollection>> _choices;
  Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _choices = _load();
  }

  Future<List<SourceBackupCollection>> _load() async {
    _cancellation.cancel();
    _cancellation = PluginCancellation();
    final choices = await widget.backup.collections(
      widget.instance,
      widget.category,
      context: widget.session,
      cancellation: _cancellation,
    );
    if (mounted) {
      _selected = {
        for (final choice in choices)
          if (widget.selected?.contains(choice.id) ?? true) choice.id,
      };
    }
    return choices;
  }

  @override
  void dispose() {
    _cancellation.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _choices,
    builder: (context, snapshot) {
      final choices = snapshot.data;
      return WowFormSheet(
        title: widget.title,
        maxHeightFraction: .8,
        body: choices == null || choices.isEmpty
            ? WowAsyncSection(
                loading: snapshot.connectionState == ConnectionState.waiting,
                error: snapshot.hasError
                    ? ht('hSourceUserBackupScopeUnavailable')
                    : null,
                onRetry: () => setState(() => _choices = _load()),
                empty: choices?.isEmpty ?? false,
                emptyMessage: ht('hSourceUserBackupNoCollections'),
                child: const SizedBox.shrink(),
              )
            : ListView.builder(
                itemCount: choices.length,
                itemBuilder: (context, index) {
                  final choice = choices[index];
                  return CheckboxListTile(
                    key: ValueKey('backup-collection:${choice.id}'),
                    title: Text(choice.label),
                    value: _selected.contains(choice.id),
                    onChanged: (selected) => setState(() {
                      if (selected ?? false) {
                        _selected.add(choice.id);
                      } else {
                        _selected.remove(choice.id);
                      }
                    }),
                  );
                },
              ),
        footer: choices == null || choices.isEmpty
            ? null
            : FilledButton(
                onPressed: () => Navigator.of(context).pop((
                  selected: _selected.length == choices.length
                      ? null
                      : _selected,
                )),
                child: Text(ht('hSave44')),
              ),
      );
    },
  );
}
