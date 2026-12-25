import 'package:flutter/material.dart';
import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../library/library_backup.dart';
import '../../shared/widgets/wow_components.dart';
import '../../shared/widgets/wow_containers.dart';
import 'settings_template.dart';

/// Presents the local library merge preview inside the responsive [WowFormSheet].
Future<bool?> showLibraryBackupPreview({
  required BuildContext context,
  required LibraryBackupPreview preview,
  LibraryBackupPreview? previous,
}) => showWowFormSheet<bool>(
  context: context,
  builder: (sheet) => WowFormSheet(
    title: ht('hMergeLibraryBackup240'),
    maxHeightFraction: 0.85,
    body: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        WowDesignTokens.space16,
        WowDesignTokens.space8,
        WowDesignTokens.space16,
        WowDesignTokens.space16,
      ),
      child: _LibraryBackupPreviewBody(preview: preview, previous: previous),
    ),
    footer: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: () => Navigator.pop(sheet, false),
          child: Text(ht('hCancel393')),
        ),
        const SizedBox(width: WowDesignTokens.space8),
        FilledButton(
          key: const ValueKey('backup-confirm-merge'),
          onPressed: preview.blockingConflicts.isEmpty
              ? () => Navigator.pop(sheet, true)
              : null,
          child: Text(ht('hMergeAndRestore238')),
        ),
      ],
    ),
  ),
);

/// Displays only one small page of a section; the backup stays local throughout.
class LibraryBackupPreviewDialog extends StatelessWidget {
  const LibraryBackupPreviewDialog({
    required this.preview,
    this.previous,
    super.key,
  });
  final LibraryBackupPreview preview;
  final LibraryBackupPreview? previous;

  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
      ),
      scrollable: true,
      title: Text(ht('hMergeLibraryBackup240')),
      content: SizedBox(
        width: 560,
        child: _LibraryBackupPreviewBody(preview: preview, previous: previous),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(ht('hCancel393')),
        ),
        FilledButton(
          key: const ValueKey('backup-confirm-merge'),
          onPressed: preview.blockingConflicts.isEmpty
              ? () => Navigator.pop(context, true)
              : null,
          child: Text(ht('hMergeAndRestore238')),
        ),
      ],
    );
  }
}

class _LibraryBackupPreviewBody extends StatelessWidget {
  const _LibraryBackupPreviewBody({required this.preview, this.previous});
  final LibraryBackupPreview preview;
  final LibraryBackupPreview? previous;

  @override
  Widget build(BuildContext context) {
    final tokens = WowDesignTokens.of(context);
    final theme = Theme.of(context);
    final nonEmpty = [
      for (final section in BackupPreviewSection.values)
        if (preview.count(section) > 0) section,
    ];
    final emptySections = [
      for (final section in BackupPreviewSection.values)
        if (preview.count(section) == 0) section,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (previous != null) ...[
          SettingsStatusBanner(
            tone: SettingsBannerTone.danger,
            title: ht('hBackupPreviewChanged'),
            message: [
              for (final section in BackupPreviewSection.values)
                if (previous!.count(section) != preview.count(section))
                  '${ht('hBackupSection_${section.name}')}: ${previous!.count(section)} → ${preview.count(section)}',
            ].join('\n'),
          ),
          // Keep the dedicated key for preview-changed assertions.
          const SizedBox.shrink(key: ValueKey('backup-preview-changed')),
        ],
        if (preview.blockingConflicts.isNotEmpty)
          SettingsStatusBanner(
            tone: SettingsBannerTone.danger,
            message: ht('hBackupBlockedExplanation'),
          ),
        WowSurfaceCard(
          margin: const EdgeInsets.only(bottom: WowDesignTokens.space12),
          padding: const EdgeInsets.all(WowDesignTokens.space12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                ht('hCreatorsWorksCategories28', [
                  preview.creators,
                  preview.works,
                  preview.categories,
                ]),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: WowDesignTokens.space8),
              Text(
                ht('hBackupMergeRules'),
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
              const SizedBox(height: WowDesignTokens.space4),
              Text(
                preview.value.containsKey('history')
                    ? ht(
                        'rExtraBackupIncludesHistoryMergeWithinExistingLimits8',
                      )
                    : ht('rExtraHistoryRemainsUnchanged9'),
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ],
          ),
        ),
        for (final section in nonEmpty)
          _PreviewSection(
            key: ValueKey('backup-section-${section.name}'),
            preview: preview,
            section: section,
          ),
        if (emptySections.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: WowDesignTokens.space4),
            child: Text(
              [
                for (final section in emptySections)
                  '${ht('hBackupSection_${section.name}')} (0)',
              ].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
          ),
      ],
    );
  }
}

class _PreviewSection extends StatefulWidget {
  const _PreviewSection({
    required this.preview,
    required this.section,
    super.key,
  });
  final LibraryBackupPreview preview;
  final BackupPreviewSection section;
  @override
  State<_PreviewSection> createState() => _PreviewSectionState();
}

class _PreviewSectionState extends State<_PreviewSection> {
  static const pageSize = 20;
  int _page = 0;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final section = widget.section, preview = widget.preview;
    final count = preview.count(section);
    final rows = _expanded
        ? preview.details(section, offset: _page * pageSize, limit: pageSize)
        : <LibraryBackupDetail>[];
    if (count == 0) {
      return ListTile(
        title: Text('${ht('hBackupSection_${section.name}')} (0)'),
      );
    }
    return WowSettingsCard(
      margin: const EdgeInsets.only(bottom: WowDesignTokens.space8),
      child: ExpansionTile(
        title: Text(
          '${ht('hBackupSection_${section.name}')} ($count)',
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
        onExpansionChanged: (value) => setState(() => _expanded = value),
        children: [
          if (_expanded && rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(ht('hBackupNoDetails')),
            ),
          if (_expanded && rows.isNotEmpty) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                key: ValueKey('backup-rows-${section.name}-$_page'),
                primary: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(rows.length, (index) {
                    final row = rows[index];
                    return ListTile(
                      key: ValueKey(
                        'backup-row-${section.name}-${_page * pageSize + index}',
                      ),
                      title: Text(
                        row.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          row.reference,
                          if (row.disposition != null)
                            ht('hBackupAccount_${row.disposition!.name}'),
                          if (row.starred != null)
                            ht('hBackupWorkOutcome', [
                              row.starred!
                                  ? ht('hStarred556')
                                  : ht('hBackupNotStarred'),
                              row.categoryNames.length,
                            ]),
                          if (row.count != null)
                            ht('hBackupHistoryCount', [row.count!]),
                        ].join('\n'),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _detail(context, row),
                    );
                  }),
                ),
              ),
            ),
            if (count > pageSize)
              Row(
                children: [
                  IconButton(
                    key: ValueKey('backup-prev-${section.name}'),
                    tooltip: ht('hBackupPreviousPage'),
                    onPressed: _page == 0
                        ? null
                        : () => setState(() => _page--),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      ht('hBackupPageRange', [
                        _page * pageSize + 1,
                        (_page * pageSize + rows.length),
                        count,
                      ]),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('backup-next-${section.name}'),
                    tooltip: ht('hBackupNextPage'),
                    onPressed: (_page + 1) * pageSize >= count
                        ? null
                        : () => setState(() => _page++),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _detail(BuildContext context, LibraryBackupDetail row) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WowDesignTokens.dialogRadius),
          ),
          scrollable: true,
          title: Text(row.title),
          content: SelectableText(
            [
              row.reference,
              if (row.incomingTitle != null && row.incomingTitle != row.title)
                ht('hBackupIncomingName', [row.incomingTitle!]),
              if (row.starred != null) ...[
                ht('hBackupWorkOutcome', [
                  row.starred! ? ht('hStarred556') : ht('hBackupNotStarred'),
                  row.categoryNames.length,
                ]),
                ...row.categoryNames,
              ],
              if (row.disposition != null)
                ht('hBackupAccount_${row.disposition!.name}'),
              if (row.conflict case final conflict?) ...[
                ht('hBackupExistingIdentity', [conflict.existingIdentity]),
                ht('hBackupIncomingIdentity', [conflict.incomingIdentity]),
                ht('hBackupBlockedExplanation'),
              ],
              if (row.count != null) ht('hBackupHistoryCount', [row.count!]),
              if (widget.section == BackupPreviewSection.missingSources)
                ht('hBackupMissingSourceExplanation'),
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(ht('hClose222')),
            ),
          ],
        ),
      );
}
