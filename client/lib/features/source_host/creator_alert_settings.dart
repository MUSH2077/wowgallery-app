import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../plugins/creator_update_channel.dart';
import '../../plugins/creator_updates.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import '../../shared/widgets/wow_toast.dart';
import 'creator_library_actions.dart';
import 'source_widgets.dart';

class CreatorBell extends ConsumerWidget {
  const CreatorBell(this.creator, {super.key});
  final String creator;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(creatorUpdatesProvider).asData?.value;
    if (updates == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: updates,
      builder: (_, __) {
        final enabled = updates.enabledFor(creator);
        return WowPressScale(
          child: IconButton(
            key: const Key('creator-reminder'),
            tooltip: ht('hUpdatesAlerts'),
            isSelected: enabled,
            icon: const Icon(Icons.notifications_none_rounded),
            selectedIcon: Icon(
              Icons.notifications_active_rounded,
              color: WowDesignTokens.of(context).accent,
            ),
            onPressed: () => editCreatorAlerts(context, ref, {creator}),
          ),
        );
      },
    );
  }
}

/// Capture the exact set of authors selected by the user, including a
/// one-time selection from the starred group. Later stars are independent.
Future<void> editCreatorAlerts(
  BuildContext context,
  WidgetRef ref,
  Set<String> authors, {
  bool batch = false,
}) => creatorUiAction(context, () async {
  final updates = await ref.read(creatorUpdatesProvider.future);
  if (updates == null || !context.mounted) return;
  final choices = await updates.options(authors);
  if (!context.mounted || updates.disposed) return;
  if (choices.isEmpty) {
    showWowToast(context, ht('hUpdatesUnavailable'));
    return;
  }
  final selected = <String>{
    for (final item in choices)
      if (!updates.enabledFor(item.target.creator) ||
          updates.rules[item.target.rule] == true)
        item.target.rule,
  };
  final result = await showWowFormSheet<Set<String>>(
    context: context,
    builder: (sheet) => StatefulBuilder(
      builder: (context, redraw) => WowFormSheet(
        title: ht(batch ? 'hUpdatesAlerts' : 'hUpdatesConfigure'),
        body: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                ht(batch ? 'hUpdatesBatchHint' : 'hUpdatesReminderHint'),
              ),
            ),
            if (batch)
              for (final a in authors)
                ListTile(
                  title: Text(updates.library.find(a)?.name ?? ''),
                  trailing: Icon(
                    choices.any((v) => v.target.creator == a)
                        ? Icons.notifications_outlined
                        : Icons.notifications_off_outlined,
                  ),
                )
            else
              for (final item in choices)
                CheckboxListTile(
                  value: selected.contains(item.target.rule),
                  title: Text(item.entry.label),
                  subtitle: Text(
                    [
                      item.source,
                      item.account.name,
                    ].where((v) => v.isNotEmpty).join(' · '),
                  ),
                  onChanged: (v) => redraw(() {
                    if (v == true) {
                      selected.add(item.target.rule);
                    } else {
                      selected.remove(item.target.rule);
                    }
                  }),
                ),
          ],
        ),
        footer: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (batch || authors.any(updates.enabledFor))
              TextButton(
                onPressed: () => Navigator.pop(sheet, <String>{}),
                child: Text(ht(batch ? 'hUpdatesBatchOff' : 'hUpdatesOff')),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(
                sheet,
                batch
                    ? {
                        for (final item in choices)
                          if (!updates.enabledFor(item.target.creator) ||
                              updates.rules[item.target.rule] == true)
                            item.target.rule,
                      }
                    : selected,
              ),
              child: Text(batch ? ht('hUpdatesBatchOn') : hostLabel('保存')),
            ),
          ],
        ),
      ),
    ),
  );
  if (result == null || !context.mounted || updates.disposed) return;
  await updates.configure(choices, result);
  if (!context.mounted) return;
  HapticFeedback.lightImpact();
  showWowToast(
    context,
    ht(
      result.isEmpty
          ? 'hUpdatesOff'
          : !updates.allowed
          ? 'hUpdatesPermissionHint'
          : 'hUpdatesEnable',
    ),
  );
});

class AlertSettingsLink extends StatelessWidget {
  const AlertSettingsLink({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.notifications_outlined),
    title: Text(ht('hUpdatesSettings')),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => context.push('/messages/settings'),
  );
}

class CreatorAlertSettings extends ConsumerWidget {
  const CreatorAlertSettings({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final value = ref.watch(creatorUpdatesProvider);
    final updates = value.asData?.value;
    return SourceScaffold(
      title: ht('hUpdatesSettings'),
      showBack: true,
      showNavigation: false,
      body: updates == null
          ? Center(
              child: value.isLoading
                  ? const CircularProgressIndicator()
                  : Text(ht('hUpdatesUnavailable')),
            )
          : ListenableBuilder(
              listenable: updates,
              builder: (context, _) {
                final policy = updates.policy;
                void save({
                  int? hours,
                  bool? paused,
                  bool? wifi,
                  int? start,
                  int? end,
                }) {
                  creatorUiAction(
                    context,
                    () => updates.savePolicy(
                      ReminderPolicy(
                        hours: hours ?? policy.hours,
                        paused: paused ?? policy.paused,
                        wifi: wifi ?? policy.wifi,
                        start: start ?? policy.start,
                        end: end ?? policy.end,
                      ),
                    ),
                  );
                }

                Widget picker(
                  String label,
                  int selected,
                  List<int> values,
                  String Function(int) text,
                  ValueChanged<int> change,
                ) => ListTile(
                  title: Text(ht(label)),
                  subtitle: Text(text(selected)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final choice = await showWowFormSheet<int>(
                      context: context,
                      builder: (sheet) => WowFormSheet(
                        title: ht(label),
                        body: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final n in values)
                              ListTile(
                                title: Text(text(n)),
                                selected: n == selected,
                                trailing: n == selected
                                    ? const Icon(Icons.check)
                                    : null,
                                onTap: () => Navigator.pop(sheet, n),
                              ),
                          ],
                        ),
                      ),
                    );
                    if (choice != null && context.mounted) change(choice);
                  },
                );
                String hour(int value) =>
                    '${value.toString().padLeft(2, '0')}:00';
                return ListView(
                  padding: wowScrollPadding(context),
                  children: [
                    if (!updates.allowed)
                      ListTile(
                        title: Text(ht('hUpdatesPermission')),
                        subtitle: Text(ht('hUpdatesPermissionHint')),
                        trailing: const Icon(Icons.open_in_new),
                        onTap: () => creatorUiAction(context, () async {
                          if (!await CreatorUpdateChannel.flag('request')) {
                            await CreatorUpdateChannel.bridge
                                .invokeMethod<void>('settings');
                          }
                          await updates.reconcile();
                        }),
                      ),
                    ListTile(
                      leading: const Icon(Icons.star_outline),
                      title: Text(ht('hUpdatesStarred')),
                      onTap: () {
                        final authors = {
                          for (final c in updates.library.items)
                            if (c.starred && !updates.library.isInRecycleBin(c))
                              c.id,
                        };
                        if (authors.isEmpty) {
                          showWowToast(context, ht('hUpdatesNoStars'));
                          return;
                        }
                        editCreatorAlerts(context, ref, authors, batch: true);
                      },
                    ),
                    SwitchListTile(
                      title: Text(ht('hUpdatesPause')),
                      subtitle: Text(ht('hUpdatesHelp')),
                      value: policy.paused,
                      onChanged: (v) => save(paused: v),
                    ),
                    picker(
                      'hUpdatesInterval',
                      policy.hours,
                      ReminderPolicy.periods,
                      (v) => ht('hUpdatesHours', [v]),
                      (v) => save(hours: v),
                    ),
                    SwitchListTile(
                      title: Text(ht('hUpdatesWifi')),
                      value: policy.wifi,
                      onChanged: (v) => save(wifi: v),
                    ),
                    SwitchListTile(
                      title: Text(ht('hUpdatesQuiet')),
                      value: policy.start != policy.end,
                      onChanged: (v) =>
                          v ? save(start: 23, end: 8) : save(end: policy.start),
                    ),
                    if (policy.start != policy.end) ...[
                      picker(
                        'hUpdatesStart',
                        policy.start,
                        [
                          for (var i = 0; i < 24; i++)
                            if (i != policy.end) i,
                        ],
                        hour,
                        (v) => save(start: v),
                      ),
                      picker(
                        'hUpdatesEnd',
                        policy.end,
                        [
                          for (var i = 0; i < 24; i++)
                            if (i != policy.start) i,
                        ],
                        hour,
                        (v) => save(end: v),
                      ),
                    ],
                    if (updates.lastChecked case final time?)
                      ListTile(
                        title: Text(ht('hUpdatesLast')),
                        subtitle: Text(
                          HostStrings.date(
                            DateTime.fromMillisecondsSinceEpoch(time),
                          ),
                        ),
                      ),
                    for (final c in updates.library.items)
                      if (updates.enabledFor(c.id) &&
                          !updates.library.isInRecycleBin(c))
                        ListTile(
                          title: Text(c.name),
                          trailing: CreatorBell(c.id),
                          onTap: () => editCreatorAlerts(context, ref, {c.id}),
                        ),
                  ],
                );
              },
            ),
    );
  }
}
