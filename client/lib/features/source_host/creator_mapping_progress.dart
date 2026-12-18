part of 'creator_library_screen.dart';

String _phaseLabel(CreatorMappingProgress p) {
  final issue = switch (p.issue) {
    CreatorMappingIssue.background => ht('hMappingBackground'),
    CreatorMappingIssue.sourceChanged => ht('hMappingChanged'),
    CreatorMappingIssue.edited => ht('hMappingEdited'),
    CreatorMappingIssue.access => ht('hMappingAccess'),
    CreatorMappingIssue.network => ht('hMappingNetwork'),
    CreatorMappingIssue.rateLimit => ht('hMappingLimited'),
    null => null,
  };
  if (issue != null) return [if (p.site != null) p.site, issue].join(' · ');
  return switch (p.phase) {
    CreatorMappingPhase.queued => ht('hQueued360'),
    CreatorMappingPhase.matching => ht('hMappingMatch'),
    CreatorMappingPhase.verifying => ht('hMappingVerify', [p.link, p.total]),
    CreatorMappingPhase.saving => ht('hMappingSave'),
    CreatorMappingPhase.completed => ht('hCompleted589'),
    CreatorMappingPhase.missing => ht('hMappingMissing'),
    CreatorMappingPhase.review => ht('hMixedPendingConfirmation'),
    CreatorMappingPhase.partial => ht('hMappingPartial'),
    CreatorMappingPhase.failed => ht('hMappingError'),
    CreatorMappingPhase.interrupted => ht('hMappingInterrupted'),
    CreatorMappingPhase.skipped => ht('hWallpaperQueueSkipped'),
  };
}

class _MappingBatch {
  _MappingBatch(this.items);
  final Map<String, CreatorMappingProgress> items;
  int count(CreatorMappingPhase phase) =>
      items.values.where((v) => v.phase == phase).length;
  int get total => items.length;
  int get finished => items.values.where((p) => !p.phase.running).length;
  int get queued => count(CreatorMappingPhase.queued);
  int get active => total - finished - queued;
  bool get running => finished < total;
  Iterable<String> get retries => items.keys.where(
    (id) => switch (items[id]!.phase) {
      CreatorMappingPhase.partial ||
      CreatorMappingPhase.failed ||
      CreatorMappingPhase.interrupted => true,
      _ => false,
    },
  );
  bool get attention => items.values.any((p) => p.phase.needsAttention);
  String get caption => total == 1
      ? _phaseLabel(items.values.single)
      : ht('hMappingProgress', [finished, total]);
  double? get fraction => total > 1 ? finished / total : null;
}

class _MappingRing extends StatelessWidget {
  const _MappingRing(this.batch, {this.size = 32});
  final _MappingBatch batch;
  final double size;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = !batch.running && batch.attention
        ? scheme.error
        : scheme.primary;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              strokeWidth: size < 20 ? 2 : 3,
              color: color,
              backgroundColor: scheme.surfaceContainerHighest,
              value: batch.running ? batch.fraction ?? (reduced ? 0 : null) : 1,
              semanticsLabel: batch.caption,
            ),
          ),
          if (size >= 20)
            Icon(
              batch.running
                  ? Icons.link
                  : batch.attention
                  ? Icons.priority_high
                  : Icons.check,
              size: size * .55,
              color: color,
            ),
        ],
      ),
    );
  }
}

/// Only the host navigation carries this marker. No mapping is started on read.
class CreatorMappingIndicator extends ConsumerWidget {
  const CreatorMappingIndicator({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(creatorLibraryProvider).asData?.value;
    final registry = ref.watch(sourceRegistryProvider).asData?.value;
    if (library == null || registry == null) return const SizedBox.shrink();
    final service = registry.creatorMapping(library);
    return ListenableBuilder(
      listenable: Listenable.merge([library, service]),
      builder: (context, _) {
        final batch = _MappingBatch(service.progress);
        if (!batch.running && !batch.attention) return const SizedBox.shrink();
        return DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Theme.of(context).colorScheme.surface,
          ),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: _MappingRing(batch, size: 13),
          ),
        );
      },
    );
  }
}

class _MappingTitle extends StatelessWidget {
  const _MappingTitle(this.service, {required this.onFilter});
  final CreatorLibraryService service;
  final ValueChanged<Set<String>> onFilter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) {
      final batch = _MappingBatch(service.progress);
      final title = ht('hCreator124');
      if (batch.total == 0) {
        return Text(title, maxLines: 1, overflow: TextOverflow.ellipsis);
      }
      final theme = Theme.of(context);
      return InkWell(
        key: const Key('creator-mapping-progress'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => showWowFormSheet<void>(
          context: context,
          builder: (sheet) => _MappingSheet(
            service,
            onFilter: (ids) {
              Navigator.pop(sheet);
              onFilter(ids);
            },
            onOpen: (id) {
              Navigator.pop(sheet);
              if (context.mounted) context.push(hostCreatorPath(id));
            },
          ),
        ),
        child: Semantics(
          button: true,
          label: '$title · ${batch.caption}',
          excludeSemantics: true,
          child: SizedBox(
            height: 52,
            child: LayoutBuilder(
              builder: (context, size) {
                final compact =
                    MediaQuery.textScalerOf(context).scale(14) > 19 ||
                    size.maxWidth < 125;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MappingRing(batch, size: compact ? 24 : 30),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!compact)
                            Text(
                              title,
                              style: theme.textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          Text(
                            batch.caption,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

class _MappingSheet extends StatelessWidget {
  const _MappingSheet(
    this.service, {
    required this.onFilter,
    required this.onOpen,
  });
  final CreatorLibraryService service;
  final ValueChanged<Set<String>> onFilter;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([service, service.library]),
    builder: (context, _) {
      final batch = _MappingBatch(service.progress);
      final count = batch.count;
      final theme = Theme.of(context);
      final visible = batch.items.entries
          .where(
            (e) =>
                e.value.phase.needsAttention ||
                e.value.phase.running &&
                    e.value.phase != CreatorMappingPhase.queued,
          )
          .toList();
      final retries = batch.retries.toSet();
      return WowFormSheet(
        title: ht('hMappingTitle'),
        body: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
          children: [
            Row(
              children: [
                _MappingRing(batch, size: 46),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ht('hMappingFinished', [batch.finished, batch.total]),
                        style: theme.textTheme.titleMedium,
                      ),
                      if (batch.running)
                        Text(
                          ht('hMappingWaiting', [batch.active, batch.queued]),
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ht('hMappingStats', [
                        count(CreatorMappingPhase.completed),
                        count(CreatorMappingPhase.missing),
                      ]),
                    ),
                    Text(
                      ht('hMappingDetails', [
                        count(CreatorMappingPhase.review),
                        retries.length,
                      ]),
                    ),
                    if (count(CreatorMappingPhase.skipped) > 0)
                      Text(
                        '${ht('hWallpaperQueueSkipped')} ${count(CreatorMappingPhase.skipped)}',
                      ),
                  ],
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.filter_alt_outlined),
                  label: Text(ht('hMappingFilter')),
                  onPressed: batch.total == 0
                      ? null
                      : () => onFilter(batch.items.keys.toSet()),
                ),
                if (retries.length > 1)
                  TextButton(
                    onPressed: () => service.refreshSelected(retries),
                    child: Text(ht('hMappingRetry')),
                  ),
              ],
            ),
            for (final e in visible)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  service.library.find(e.key)?.name ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(_phaseLabel(e.value)),
                onTap: () => onOpen(e.key),
                trailing: retries.contains(e.key)
                    ? TextButton(
                        onPressed: () => service.refreshSelected([e.key]),
                        child: Text(ht('hRetry659')),
                      )
                    : e.value.phase == CreatorMappingPhase.review
                    ? TextButton(
                        onPressed: () => onOpen(e.key),
                        child: Text(ht('hSettingsDetails')),
                      )
                    : null,
              ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(ht('hMappingHide')),
            ),
          ],
        ),
      );
    },
  );
}
