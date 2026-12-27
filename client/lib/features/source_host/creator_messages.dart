import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../library/creator_update_store.dart';
import '../../plugins/creator_updates.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';
import 'creator_library_actions.dart';
import 'creator_alert_settings.dart';
import 'source_widgets.dart';
import 'work_multipage_prefetcher.dart';

class CreatorInboxButton extends ConsumerWidget {
  const CreatorInboxButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(creatorUpdatesProvider).asData?.value;
    Widget button(int count) => WowPressScale(
      child: IconButton(
        key: const Key('creator-inbox'),
        tooltip: count == 0 ? ht('hUpdatesInbox') : ht('hUpdatesBell', [count]),
        onPressed: () => context.push('/messages'),
        icon: Badge(
          isLabelVisible: count > 0,
          label: Text(
            count > 99 ? '99+' : '$count',
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          child: const Icon(Icons.notifications_none_rounded),
        ),
      ),
    );
    return updates == null
        ? button(0)
        : ListenableBuilder(
            listenable: updates,
            builder: (_, __) => button(updates.unread),
          );
  }
}

class CreatorMessages extends ConsumerWidget {
  const CreatorMessages({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final result = ref.watch(creatorUpdatesProvider);
    final updates = result.asData?.value;
    if (updates == null) {
      return SourceScaffold(
        title: ht('hUpdatesInbox'),
        showBack: true,
        showNavigation: false,
        body: Center(
          child: result.isLoading
              ? const CircularProgressIndicator()
              : TextButton(
                  onPressed: () => ref.invalidate(creatorUpdatesProvider),
                  child: Text(ht('hUpdatesFailed')),
                ),
        ),
      );
    }
    return CreatorInboxList(updates);
  }
}

/// Index into a group is deliberately not used as a read receipt: new arrivals
/// may update the group while a detail page is on top of it.
class InboxDetailReceipt {
  InboxDetailReceipt(this.opened);
  final VoidCallback opened;
}

class CreatorInboxList extends ConsumerStatefulWidget {
  const CreatorInboxList(this.updates, {super.key});
  final CreatorUpdates updates;
  @override
  ConsumerState<CreatorInboxList> createState() => _CreatorInboxListState();
}

class _CreatorInboxListState extends ConsumerState<CreatorInboxList> {
  CreatorUpdates get updates => widget.updates;
  int filter = 0, limit = 30;
  final expanded = <(String, int)>{};
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    scroll.addListener(_extend);
  }

  void _extend() {
    if (scroll.position.extentAfter < 400 && limit < updates.messages.length) {
      setState(() => limit += 30);
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> _open(CreatorMessage item) => creatorUiAction(context, () async {
    if (!await updates.current(item)) {
      if (mounted) showWowToast(context, ht('hUpdatesUnknown'));
      return;
    }
    if (!mounted) return;
    await context.push(
      workPath(item.work.ref),
      extra: InboxDetailReceipt(() {
        if (mounted && item.unread) {
          creatorUiAction(context, () => updates.read([item]));
        }
      }),
    );
  });

  void _actions(CreatorMessage message, List<CreatorMessage> group) {
    showWowActionSheet<void>(
      context: context,
      builder: (sheet) => WowActionSheet(
        sections: [
          WowActionSection(
            children: [
              if (message.unread)
                ListTile(
                  leading: const Icon(Icons.done),
                  title: Text(ht('hUpdatesMark')),
                  onTap: () {
                    Navigator.pop(sheet);
                    creatorUiAction(context, () => updates.read([message]));
                  },
                ),
              if (group.length > 1 && group.any((v) => v.unread))
                ListTile(
                  leading: const Icon(Icons.done_all),
                  title: Text(ht('hUpdatesMarkGroup')),
                  onTap: () {
                    Navigator.pop(sheet);
                    creatorUiAction(context, () => updates.read(group));
                  },
                ),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: Text(ht('hUpdatesAlerts')),
                onTap: () {
                  Navigator.pop(sheet);
                  editCreatorAlerts(context, ref, {message.creator});
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _group(BuildContext context, List<CreatorMessage> items) {
    final first = items.first;
    final creator = updates.library.find(first.creator);
    final key = (first.creator, first.batch);
    final open = expanded.contains(key);
    final tokens = WowDesignTokens.of(context);
    return Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(WowDesignTokens.cardRadius),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(
                creator?.name ?? ht('hUpdatesGroup'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                HostStrings.date(
                  DateTime.fromMillisecondsSinceEpoch(first.batch),
                ),
              ),
              trailing: CreatorBell(first.creator),
              onTap: () => context.push(hostCreatorPath(first.creator)),
            ),
            for (final item in items.take(open ? items.length : 3))
              _work(item, items),
            if (items.length > 3)
              TextButton(
                onPressed: () => setState(() {
                  if (open) {
                    expanded.remove(key);
                  } else {
                    expanded.add(key);
                  }
                }),
                child: Text(
                  open
                      ? ht('hUpdatesCollapse')
                      : '${ht('hUpdatesExpand')} · ${ht('hUpdatesCount', [items.length])}',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _work(CreatorMessage item, List<CreatorMessage> group) {
    final work = item.work;
    final title = (work.data['title'] as String?)?.trim() ?? '';
    final restricted = isRestrictedPreviewWork(updates.registry, work);
    final tokens = WowDesignTokens.of(context);
    final label = ht(switch (item.kind) {
      'published' => 'hUpdatesLive',
      'indexed' => 'hUpdatesIndexed',
      _ => 'hUpdatesFound',
    });
    final name = updates.registry.store.metadata(work.instanceId)?.name;
    return InkWell(
      key: ValueKey(item.sequence),
      onTap: () => _open(item),
      enableFeedback: false,
      onLongPress: () => _actions(item, group),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(
                WowDesignTokens.controlRadius,
              ),
              child: SizedBox.square(
                dimension: 68,
                child: restricted || work.assets.isEmpty
                    ? ColoredBox(
                        color: tokens.subtle,
                        child: Icon(
                          restricted
                              ? Icons.visibility_off_outlined
                              : Icons.image_outlined,
                        ),
                      )
                    : SourceArtwork(
                        updates.registry,
                        work,
                        quality: 'thumbnail',
                        fixed: true,
                        showBadges: false,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title.isNotEmpty && !restricted)
                    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(
                    [?name, label].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (item.unread)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Semantics(
                  label: ht('hUpdatesUnread'),
                  child: CircleAvatar(
                    radius: 4,
                    backgroundColor: tokens.accent,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final visible = updates.messages
          .where(
            (m) => switch (filter) {
              1 => m.unread,
              2 => m.special,
              _ => true,
            },
          )
          .toList();
      final groups = <(String, int), List<CreatorMessage>>{};
      for (final item in visible) {
        groups.putIfAbsent((item.creator, item.batch), () => []).add(item);
      }
      final rows = groups.values.take(limit).toList();
      final labels = ['hUpdatesAll', 'hUpdatesUnread', 'hUpdatesSpecial'];
      return SourceScaffold(
        title: ht('hUpdatesInbox'),
        showNavigation: false,
        showBack: true,
        actions: [
          if (visible.any((m) => m.unread))
            WowPressScale(
              child: IconButton(
                tooltip: ht('hUpdatesMarkAll'),
                icon: const Icon(Icons.done_all),
                onPressed: () =>
                    creatorUiAction(context, () => updates.read(visible)),
              ),
            ),
          WowPressScale(
            child: IconButton(
              tooltip: ht('hUpdatesSettings'),
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => context.push('/messages/settings'),
            ),
          ),
        ],
        body: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(ht(labels[i])),
                        selected: filter == i,
                        onSelected: (_) {
                          if (scroll.hasClients) scroll.jumpTo(0);
                          setState(() {
                            filter = i;
                            limit = 30;
                          });
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (updates.busy)
              ListTile(
                title: LinearProgressIndicator(
                  value: updates.total == 0
                      ? null
                      : updates.finished / updates.total,
                ),
                subtitle: Text(
                  '${updates.finished} / ${updates.total}',
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                trailing: IconButton(
                  tooltip: ht('hUpdatesStop'),
                  icon: const Icon(Icons.stop_circle_outlined),
                  onPressed: updates.cancel,
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await updates.checkDue(manual: true);
                },
                child: ListView.builder(
                  controller: scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: wowScrollPadding(context, const EdgeInsets.all(12)),
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index > 0) return _group(context, rows[index - 1]);
                    return Column(
                      children: [
                        if (!updates.allowed && updates.active)
                          const AlertSettingsLink(),
                        for (final issue in updates.problems.entries)
                          ListTile(
                            title: Text(
                              updates.registry.store
                                      .metadata(issue.key)
                                      ?.name ??
                                  ht('hUpdatesPartial'),
                            ),
                            subtitle: Text(
                              ht(switch (issue.value) {
                                'auth' ||
                                'forbidden' ||
                                'permission' => 'hUpdatesAuth',
                                'rate_limit' ||
                                'rate_limited' => 'hUpdatesLimit',
                                _ => 'hUpdatesPartial',
                              }),
                            ),
                            onTap: () => updates.checkDue(manual: true),
                          ),
                        for (final option in updates.gaps.values)
                          ListTile(
                            title: Text(
                              '${option.source} · ${option.entry.label}',
                            ),
                            subtitle: Wrap(
                              children: [
                                TextButton(
                                  onPressed: () => updates.checkDue(
                                    manual: true,
                                    gap: option,
                                  ),
                                  child: Text(ht('hUpdatesContinue')),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final confirmed =
                                        await showWowConfirmDialog(
                                          context: context,
                                          title: ht('hUpdatesReset'),
                                          message: ht('hUpdatesResetHint'),
                                          confirmLabel: ht('hUpdatesReset'),
                                        );
                                    if (confirmed && mounted) {
                                      await updates.checkDue(
                                        manual: true,
                                        gap: option,
                                        reset: true,
                                      );
                                    }
                                  },
                                  child: Text(ht('hUpdatesReset')),
                                ),
                              ],
                            ),
                          ),
                        if (rows.isEmpty && !updates.busy)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 48,
                              horizontal: 20,
                            ),
                            child: Column(
                              children: [
                                const Icon(
                                  Icons.notifications_none_rounded,
                                  size: 44,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  ht(
                                    filter == 0
                                        ? 'hUpdatesNothing'
                                        : 'hUpdatesEmpty',
                                  ),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                if (filter == 0) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    ht('hUpdatesBaseline'),
                                    textAlign: TextAlign.center,
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        updates.checkDue(manual: true),
                                    child: Text(ht('hUpdatesCheck')),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
