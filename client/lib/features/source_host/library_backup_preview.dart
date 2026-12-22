import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../library/library_backup.dart';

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
      scrollable: true,
      title: Text(ht('hMergeLibraryBackup240')),
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (previous != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  ht('hBackupPreviewChanged'),
                  key: const ValueKey('backup-preview-changed'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (previous != null)
              for (final section in BackupPreviewSection.values)
                if (previous!.count(section) != preview.count(section))
                  Text(
                    '${ht('hBackupSection_${section.name}')}: ${previous!.count(section)} → ${preview.count(section)}',
                  ),
            Text(
              ht('hCreatorsWorksCategories28', [
                preview.creators,
                preview.works,
                preview.categories,
              ]),
            ),
            const SizedBox(height: 8),
            Text(ht('hBackupMergeRules')),
            const SizedBox(height: 8),
            Text(
              preview.value.containsKey('history')
                  ? ht('rExtraBackupIncludesHistoryMergeWithinExistingLimits8')
                  : ht('rExtraHistoryRemainsUnchanged9'),
            ),
            if (preview.blockingConflicts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  ht('hBackupBlockedExplanation'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            for (final section in BackupPreviewSection.values)
              _PreviewSection(
                key: ValueKey('backup-section-${section.name}'),
                preview: preview,
                section: section,
              ),
          ],
        ),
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
    return ExpansionTile(
      title: Text('${ht('hBackupSection_${section.name}')} ($count)'),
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
                  onPressed: _page == 0 ? null : () => setState(() => _page--),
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
    );
  }

  Future<void> _detail(BuildContext context, LibraryBackupDetail row) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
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
