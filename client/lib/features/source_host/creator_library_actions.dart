import '../../core/design_tokens.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/creator_library_service.dart';
import '../../plugins/source_registry.dart';
import 'group_tree_ui.dart';
import 'source_widgets.dart';
import '../../shared/widgets/host_action_theme.dart';
import '../../shared/widgets/wow_interactive_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../library/library_providers.dart';
import '../../library/library_activity.dart';
import '../../shared/widgets/wow_toast.dart';

String hostCreatorPath(String id) =>
    '/creator-library/${Uri.encodeComponent(id)}';

class AuthorLibraryButton extends ConsumerWidget {
  const AuthorLibraryButton(
    this.registry,
    this.creatorRef,
    this.creator, {
    this.compact = false,
    this.openAfterImport = true,
    this.enabled = true,
    this.floatingDock = false,
    super.key,
  });
  final SourceRegistry registry;
  final CreatorRef creatorRef;
  final Map<String, dynamic> creator;
  final bool compact;
  final bool openAfterImport;
  final bool enabled;
  final bool floatingDock;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final state = ref.watch(creatorLibraryProvider);
    final store = state.asData?.value;
    final activity = ref.watch(libraryActivityProvider(registry));
    final key = libraryCreatorKey(creatorRef);
    final busy = activity.busy(key);
    Widget button() {
      final service = store == null ? null : registry.creatorMapping(store);
      final saved = service?.imported(creatorRef, creator);
      final valid =
          service?.canImport(CreatorImportItem(creatorRef, creator)) == true;
      final label = saved == null
          ? ht('hAddCreatorToLibrary703')
          : ht('hInLibrary584');
      final tooltip = busy
          ? ht('hProcessing123')
          : saved == null && store != null && !valid
          ? ht('hCreatorNotImportable')
          : ht('hCreator33', [label]);
      void tap() {
        if (saved == null) {
          activity.run(
            key,
            'import',
            () => addHostCreator(
              context,
              registry,
              creatorRef,
              creator,
              openAfterImport: openAfterImport,
            ),
          );
        } else {
          context.push(hostCreatorPath(saved.id));
        }
      }

      final hostAccent = hostActionAccentColor(HostTheme.of(context));
      final savedState = saved != null;
      final isZh = HostStrings.locale.languageCode == 'zh';
      final compactLabel = savedState
          ? (isZh ? '已入库' : 'Saved')
          : (isZh ? '入库' : 'Save');
      final iconData = savedState
          ? Icons.library_add_check_rounded
          : Icons.library_add_outlined;
      final canTap =
          !(!enabled || busy || store == null || (!valid && saved == null));
      if (floatingDock) {
        final onSurface = Theme.of(context).colorScheme.onSurface;
        return RepaintBoundary(
          key: const ValueKey('detail-library-dock'),
          child: WowGlassSurface(
            borderRadius: BorderRadius.circular(WowDesignTokens.pillRadius),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Material(
              type: MaterialType.transparency,
              child: WowPressScale(
                enabled: canTap,
                child: Tooltip(
                  message: tooltip,
                  child: GestureDetector(
                    onLongPress: !enabled || busy || saved == null
                        ? null
                        : () => manageLibraryCreator(
                            context,
                            registry.creatorMapping(store!),
                            saved,
                          ),
                    child: IconButton(
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(48),
                        iconSize: 22,
                        foregroundColor: savedState ? hostAccent : onSurface,
                      ),
                      onPressed: canTap ? tap : null,
                      icon: busy
                          ? HostActionProgress(color: hostAccent)
                          : WowActivationBurst(
                              active: savedState,
                              color: hostAccent,
                              particles: false,
                              liftDy: -2.5,
                              child: Icon(iconData, size: 22),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      final action = Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          enableFeedback: false,
          onLongPress: !enabled || busy || saved == null
              ? null
              : () => manageLibraryCreator(
                  context,
                  registry.creatorMapping(store!),
                  saved,
                ),
          child: compact
              ? FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: canTap ? tap : null,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (busy)
                          const HostActionProgress()
                        else
                          WowActivationBurst(
                            active: savedState,
                            color: hostAccent,
                            particles: false,
                            liftDy: -2.5,
                            child: Icon(iconData, size: 18),
                          ),
                        const SizedBox(width: 4),
                        Text(
                          compactLabel,
                          maxLines: 1,
                          softWrap: false,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                )
              : FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: canTap ? tap : null,
                  icon: busy
                      ? const HostActionProgress()
                      : WowActivationBurst(
                          active: savedState,
                          color: hostAccent,
                          particles: false,
                          liftDy: -2.5,
                          child: Icon(iconData, size: 19),
                        ),
                  label: Text(label),
                ),
        ),
      );
      return WowPressScale(
        enabled: canTap,
        child: HostActionTheme(
          instanceId: creatorRef.instanceId,
          mark: true,
          selected: savedState,
          child: action,
        ),
      );
    }

    return store == null
        ? button()
        : ListenableBuilder(
            listenable: store,
            builder: (context, _) => button(),
          );
  }
}

class _CreatorTextDialog extends StatefulWidget {
  const _CreatorTextDialog({this.initial = '', required this.builder});
  final String initial;
  final Widget Function(BuildContext, TextEditingController) builder;
  @override
  State<_CreatorTextDialog> createState() => _CreatorTextDialogState();
}

class _CreatorTextDialogState extends State<_CreatorTextDialog> {
  late final _text = TextEditingController(text: widget.initial);
  @override
  Widget build(BuildContext context) {
    HostStrings.bind(context);
    return widget.builder(context, _text);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }
}

Future<void> creatorUiAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      showWowToast(context, sourceError(e), tone: WowToastTone.error);
    }
  }
}

Future<void> addHostCreator(
  BuildContext context,
  SourceRegistry registry,
  CreatorRef ref,
  Map<String, dynamic> creator, {
  bool openAfterImport = true,
}) async {
  final route = ModalRoute.of(context);
  try {
    final library = await registry.creatorLibrary;
    final id = await registry
        .creatorMapping(library)
        .addFromCreator(ref, creator);
    if (context.mounted && route?.isCurrent != false && openAfterImport) {
      unawaited(context.push<void>(hostCreatorPath(id)));
    }
  } catch (error) {
    if (context.mounted && route?.isCurrent != false) {
      showWowToast(context, sourceError(error), tone: WowToastTone.error);
    }
  }
}

Future<String?> creatorNameDialog(
  BuildContext context, {
  String initial = '',
  String? title,
}) async {
  return showWowNameSheet(
    context: context,
    title: title ?? hostLabel('作者名称'),
    initial: initial,
    maxLength: 120,
    label: ht('hName347'),
  );
}

Future<String?> editCreatorAccount(
  BuildContext context,
  CreatorLibraryService service,
  String? creatorId, {
  CreatorAccount? account,
  String? creatingName,
}) async {
  final available = await service.sources();
  if (!context.mounted) return null;
  String? instance = account?.instanceId.isNotEmpty == true
      ? account!.instanceId
      : null;
  if (!available.any((v) => v.$1.id == instance)) instance = null;
  if (!available.any(
    (v) => v.$1.id == instance && v.$2.capabilities.supports('resolveCreator'),
  )) {
    instance = null;
  }
  var busy = false;
  String? error;
  final saved = await showWowFormSheet<String>(
    context: context,
    builder: (dialog) => _CreatorTextDialog(
      initial: account?.url ?? '',
      builder: (dialog, text) => StatefulBuilder(
        builder: (dialog, refresh) => WowFormSheet.fields(
          title: account == null
              ? ht('hAddSiteAccount485')
              : ht('hEditSiteLink65'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: text,
                  decoration: InputDecoration(
                    labelText: ht('hCreatorProfileOrCreatorIdWithAn708'),
                  ),
                  maxLength: 4096,
                ),
                DropdownButtonFormField<String>(
                  initialValue: instance,
                  decoration: InputDecoration(
                    labelText: ht('hSourceInstanceToUse444'),
                  ),
                  isExpanded: true,
                  items: [
                    DropdownMenuItem<String>(
                      value: null,
                      child: Text(ht('hSavePublicLinkOnly275')),
                    ),
                    for (final source in available.where(
                      (s) => s.$2.capabilities.supports('resolveCreator'),
                    ))
                      DropdownMenuItem(
                        value: source.$1.id,
                        child: Text(
                          source.$1.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) => refresh(() => instance = value),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(dialog).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialog),
              child: Text(ht('hCancel393')),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      refresh(() => busy = true);
                      try {
                        var next = instance == null
                            ? CreatorAccount.fromJson({
                                'id': account?.id ?? creatorUuid(),
                                'url': publicCreatorUrl(text.text),
                                'name': Uri.parse(text.text).host,
                                'status': 'external',
                              })
                            : await service.resolve(instance!, text.text);
                        if (!dialog.mounted ||
                            ModalRoute.of(dialog)?.isCurrent != true) {
                          return;
                        }
                        if (account != null) {
                          next = next.copy({
                            'id': account.id,
                            'origin': 'manual',
                          });
                        }
                        final owner = service.library.owner(
                          next,
                          except: creatorId,
                        );
                        if (creatorId == null) {
                          final id =
                              owner?.id ??
                              await service.library.addAccount(
                                creatingName ?? next.name,
                                next,
                              );
                          if (dialog.mounted) {
                            Navigator.pop(dialog, id);
                          }
                          return;
                        }
                        var shared = false;
                        if (owner != null && dialog.mounted) {
                          final choice = await showWowFormSheet<String>(
                            context: dialog,
                            builder: (child) => WowFormSheet.fields(
                              title: ht('hAccountIsLinkedToAnotherCreator642'),
                              content: Text(
                                ht('hThisAccountAlreadyBelongsTo139', [
                                  owner.name,
                                ]),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(child, 'reject'),
                                  child: Text(ht('hDoNotAdd83')),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(child, 'merge'),
                                  child: Text(ht('hMergeCreators241')),
                                ),
                                FilledButton(
                                  onPressed: () =>
                                      Navigator.pop(child, 'shared'),
                                  child: Text(ht('hKeepAsSharedAccount694')),
                                ),
                              ],
                            ),
                          );
                          if (choice == 'merge') {
                            await service.library.merge(owner.id, creatorId);
                            if (dialog.mounted) {
                              Navigator.pop(dialog);
                            }
                            return;
                          }
                          if (choice == 'reject') {
                            await service.library.rejectAccount(
                              creatorId,
                              next,
                            );
                            if (dialog.mounted) {
                              Navigator.pop(dialog, creatorId);
                            }
                            return;
                          }
                          if (choice != 'shared') {
                            if (dialog.mounted) {
                              refresh(() => busy = false);
                            }
                            return;
                          }
                          shared = true;
                        }
                        await service.library.bind(
                          creatorId,
                          next.copy({
                            'status': next.bound ? 'ready' : 'external',
                          }),
                          shared: shared,
                        );
                        if (dialog.mounted) {
                          Navigator.pop(dialog, creatorId);
                        }
                      } catch (e) {
                        if (dialog.mounted) {
                          refresh(() {
                            error = sourceError(e);
                            busy = false;
                          });
                        }
                      }
                    },
              child: Text(busy ? ht('hVerifying647') : ht('hSave44')),
            ),
          ],
        ),
      ),
    ),
  );
  return saved;
}

Future<String?> createLibraryCreator(
  BuildContext context,
  CreatorLibraryService service,
) async {
  final mode = await showWowActionSheet<String>(
    context: context,
    builder: (sheet) => WowActionSheet(
      sections: [
        WowActionSection(
          children: [
            ListTile(
              leading: const HostActionIcon(null, Icons.link),
              title: Text(ht('hAddFromCreatorProfile489')),
              onTap: () => Navigator.pop(sheet, 'url'),
            ),
            ListTile(
              leading: const HostActionIcon(null, Icons.person_search_outlined),
              title: Text(ht('hSearchCreatorMappings476')),
              subtitle: Text(
                ht('hFindCrossSiteAccountsUsingEnabledMapping446'),
              ),
              onTap: () => Navigator.pop(sheet, 'mapping'),
            ),
            ListTile(
              leading: const HostActionIcon(null, Icons.person_add_outlined),
              title: Text(ht('hCreateACreatorRecordManually455')),
              onTap: () => Navigator.pop(sheet, 'manual'),
            ),
          ],
        ),
      ],
    ),
  );
  if (mode == null || !context.mounted) return null;
  if (mode == 'manual' || mode == 'url') {
    final name = await creatorNameDialog(
      context,
      title: ht('hCreateHostCreator272'),
    );
    if (name == null) return null;
    if (mode == 'url' && context.mounted) {
      return editCreatorAccount(context, service, null, creatingName: name);
    }
    if (mode == 'url') return null;
    return (await service.library.add(name)).id;
  }
  late TextEditingController query;
  var rows = <Map<String, dynamic>>[];
  var busy = false;
  String? error;
  Future<void> search(
    BuildContext dialog,
    void Function(VoidCallback) refresh,
  ) async {
    if (busy || query.text.trim().isEmpty) return;
    final submitted = query.text.trim();
    refresh(() => busy = true);
    try {
      final result = await service.searchMapping(
        submitted,
        provider: service.library.settings['mappingProvider'] as String?,
      );
      if (dialog.mounted && ModalRoute.of(dialog)?.isCurrent == true) {
        refresh(() {
          rows = result;
          error = null;
          busy = false;
        });
      }
    } catch (e) {
      if (dialog.mounted && ModalRoute.of(dialog)?.isCurrent == true) {
        refresh(() {
          error = sourceError(e);
          busy = false;
        });
      }
    }
  }

  final selected = await showWowFormSheet<Map<String, dynamic>>(
    context: context,
    builder: (dialog) => _CreatorTextDialog(
      builder: (dialog, text) {
        query = text;
        return StatefulBuilder(
          builder: (dialog, refresh) => WowFormSheet.fields(
            title: ht('hFindCreatorMappings116'),
            scrollable: false,
            content: SizedBox(
              width: 520,
              height: 380,
              child: Column(
                children: [
                  TextField(
                    controller: query,
                    enabled: !busy,
                    decoration: InputDecoration(
                      labelText: ht('hNameTagOrAlias348'),
                    ),
                    onSubmitted: (_) => search(dialog, refresh),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: busy ? null : () => search(dialog, refresh),
                      child: Text(ht('hSearch465')),
                    ),
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (error != null) Text(error!),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final row in rows)
                          ListTile(
                            title: Text('${row['name']}'),
                            subtitle: Text(
                              '${row['recordId']} · ${(row['aliases'] as List? ?? []).join(' / ')}',
                            ),
                            enabled: row['deleted'] != true,
                            onTap: () => Navigator.pop(dialog, row),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(ht('hCancel393')),
              ),
            ],
          ),
        );
      },
    ),
  );
  if (selected == null) return null;
  final creator = await service.library.add(
    '${selected['name']}',
    selectedMapping: selected,
  );
  return creator.id;
}

Future<void> manageLibraryCreator(
  BuildContext context,
  CreatorLibraryService service,
  LibraryCreator creator,
) async {
  final isZh = HostStrings.locale.languageCode == 'zh';
  final latest = service.library.find(creator.id) ?? creator;
  final inTrash = service.library.isInRecycleBin(latest);
  final danger = WowDesignTokens.of(context).danger;
  final warning = WowDesignTokens.of(context).warning;
  final action = await showWowActionSheet<String>(
    context: context,
    builder: (sheet) => WowActionSheet(
      sections: [
        WowActionSection(
          children: [
            ListTile(
              leading: Icon(
                latest.starred
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                color: latest.starred ? warning : null,
              ),
              title: Text(
                latest.starred
                    ? (isZh ? '取消星标' : 'Remove star')
                    : (isZh ? '星标创作者' : 'Star creator'),
              ),
              onTap: () => Navigator.pop(sheet, 'star'),
            ),
            for (final entry in {
              'groups': isZh ? '管理所属分组' : 'Manage groups',
              'rename': ht('hChangeName557'),
              'merge': ht('hMergeCreators241'),
              'split': ht('hSplitAccounts119'),
            }.entries)
              ListTile(
                title: Text(entry.value),
                onTap: () => Navigator.pop(sheet, entry.key),
              ),
            if (inTrash)
              ListTile(
                leading: const Icon(Icons.restore_from_trash_rounded),
                title: Text(isZh ? '从回收站还原' : 'Restore from Recycle Bin'),
                onTap: () => Navigator.pop(sheet, 'restore'),
              ),
          ],
        ),
        WowActionSection(
          destructive: true,
          children: [
            ListTile(
              leading: Icon(
                inTrash
                    ? Icons.delete_forever_outlined
                    : Icons.delete_outline_rounded,
                color: danger,
              ),
              title: Text(
                inTrash
                    ? (isZh ? '彻底删除创作者记录' : 'Delete creator permanently')
                    : (isZh ? '移至回收站' : 'Move to Recycle Bin'),
                style: TextStyle(color: danger),
              ),
              onTap: () =>
                  Navigator.pop(sheet, inTrash ? 'delete_permanent' : 'trash'),
            ),
          ],
        ),
      ],
    ),
  );
  if (!context.mounted || action == null) return;
  if (action == 'star') {
    await service.library.toggleStar(latest.id);
    return;
  }
  if (action == 'groups') {
    await showGroupMultiSelectSheet(
      context: context,
      listenable: service.library,
      readTree: () => service.library.groupTree,
      readSelected: () =>
          service.library.find(creator.id)?.groupIds ?? const <String>{},
      title: isZh ? '管理所属分组' : 'Manage groups',
      onToggle: (groupId, selected) async {
        final current =
            service.library.find(creator.id)?.groupIds ?? const <String>{};
        final next = {...current};
        if (selected) {
          next.add(groupId);
        } else {
          next.remove(groupId);
        }
        await service.library.setCreatorGroups(creator.id, next);
      },
      onCreate: (name, parentId) async {
        final id = await service.library.createGroup(name, parentId: parentId);
        final current =
            service.library.find(creator.id)?.groupIds ?? const <String>{};
        await service.library.setCreatorGroups(creator.id, {...current, id});
      },
    );
    return;
  }
  if (action == 'rename') {
    final name = await creatorNameDialog(context, initial: latest.name);
    if (name != null) await service.library.rename(latest.id, name);
  }
  if (action == 'trash') {
    await service.library.moveToRecycleBin(latest.id);
    if (context.mounted) {
      showWowToast(
        context,
        isZh
            ? '已将「${latest.name}」移至回收站'
            : 'Moved "${latest.name}" to Recycle Bin',
        actionLabel: ht('hUndo120'),
        onAction: () => unawaited(
          creatorUiAction(
            context,
            () => service.library.restoreFromRecycleBin(latest.id),
          ),
        ),
      );
    }
    return;
  }
  if (action == 'restore') {
    await service.library.restoreFromRecycleBin(latest.id);
    return;
  }
  if (action == 'delete_permanent') {
    if (!context.mounted) return;
    final confirm = await showWowConfirmDialog(
      context: context,
      title: isZh
          ? '彻底删除「${latest.name}」？'
          : 'Delete "${latest.name}" permanently?',
      message: isZh
          ? '将从本地作者库永久移除此创作者记录，不会影响各站点的关注状态。'
          : 'This permanently removes the local creator record without changing your follows on any site.',
      confirmLabel: isZh ? '彻底删除' : 'Delete permanently',
      destructive: true,
    );
    if (confirm == true) await service.library.remove(latest.id);
    return;
  }
  if (action == 'merge') {
    if (!context.mounted) return;
    final other = await showWowFormSheet<String>(
      context: context,
      builder: (dialog) => WowFormSheet.options(
        title: ht('hChooseTheCreatorToMergeInto564'),
        children: [
          for (final c in service.library.items.where(
            (c) => c.id != creator.id,
          ))
            ListTile(
              onTap: () => Navigator.pop(dialog, c.id),
              title: Text(c.name),
            ),
        ],
      ),
    );
    if (other != null) await service.library.merge(other, creator.id);
  }
  if (action == 'split') {
    if (!context.mounted) return;
    final selected = <String>{};
    var name = '';
    final accepted = await showWowFormSheet<bool>(
      context: context,
      builder: (dialog) => _CreatorTextDialog(
        builder: (dialog, text) => StatefulBuilder(
          builder: (dialog, refresh) => WowFormSheet.fields(
            title: ht('hSplitIntoANewCreator118'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      onChanged: (value) => name = value,
                      controller: text,
                      decoration: InputDecoration(
                        labelText: ht('hNewCreatorName553'),
                      ),
                    ),
                    for (final a in creator.accounts)
                      CheckboxListTile(
                        title: Text(a.name),
                        subtitle: Text(a.url.isEmpty ? a.creatorId : a.url),
                        value: selected.contains(a.id),
                        onChanged: (v) => refresh(() {
                          if (v == true) {
                            selected.add(a.id);
                          } else {
                            selected.remove(a.id);
                          }
                        }),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(ht('hCancel393')),
              ),
              FilledButton(
                onPressed:
                    selected.isEmpty ||
                        selected.length == creator.accounts.length
                    ? null
                    : () => Navigator.pop(dialog, true),
                child: Text(ht('hSplit117')),
              ),
            ],
          ),
        ),
      ),
    );
    if (accepted == true) {
      await service.library.split(creator.id, selected, name);
    }
  }
}
