import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../library/library_activity.dart';
import '../../library/library_providers.dart';
import '../../plugins/creator_library_service.dart';
import '../../plugins/source_registry.dart';
import 'creator_selection_overlay.dart';
import 'source_widgets.dart';
import '../../shared/widgets/wow_toast.dart';

/// Builds a [SelectableCreator] descriptor for a plugin creator card map.
SelectableCreator selectableCreatorFromMap(
  String instanceId,
  Map<String, dynamic> creator,
) {
  final item = CreatorImportItem.fromCreator(instanceId, creator);
  final avatarResource = creator['avatarResource'] is Map
      ? jsonMap(creator['avatarResource'])
      : null;
  final name =
      '${creator['displayName'] ?? creator['name'] ?? creator['id'] ?? ''}';
  return SelectableCreator(
    key: libraryCreatorKey(item.ref),
    name: name,
    instanceId: instanceId,
    creatorId: '${creator['id'] ?? ''}',
    avatarUrl: creator['avatarUrl'] as String?,
    avatarResource: avatarResource == null || avatarResource.isEmpty
        ? null
        : avatarResource,
    subtitle: creator['totalWorks'] == null
        ? null
        : ht('hWorks23', [creator['totalWorks']]),
    payload: item,
  );
}

/// Wraps a plugin creator list with long-press animated multi-selection and a
/// floating author-avatar capsule that imports selected creators into the host
/// creator library.
class CreatorImportSelectionHost extends ConsumerWidget {
  const CreatorImportSelectionHost({
    required this.registry,
    required this.instanceId,
    required this.creators,
    required this.controller,
    required this.contextKey,
    required this.child,
    this.scrollController,
    super.key,
  });

  final SourceRegistry registry;
  final String instanceId;
  final String contextKey;
  final List<Map<String, dynamic>> creators;
  final CreatorSelectionController controller;
  final ScrollController? scrollController;
  final Widget child;

  bool _eligible(
    CreatorImportItem item,
    CreatorLibraryService service,
    LibraryActivity activity,
  ) =>
      service.canImport(item) &&
      service.imported(item.ref, item.creator) == null &&
      !activity.busy(libraryCreatorKey(item.ref));

  Future<void> _submitImport(
    BuildContext context,
    CreatorLibraryService service,
    LibraryActivity activity,
    List<SelectableCreator> selected,
  ) async {
    if (controller.running || selected.isEmpty) return;
    final items = [
      for (final creator in selected)
        if (creator.payload is CreatorImportItem)
          creator.payload as CreatorImportItem,
    ];
    if (items.isEmpty) return;
    final revision = controller.revision;
    controller.setRunning(true);
    CreatorImportResult? result;
    try {
      await activity.runMany(
        items.map((item) => libraryCreatorKey(item.ref)),
        'import',
        () async {
          result = await service.importCreators(items);
        },
      );
    } finally {
      if (revision == controller.revision) {
        controller.setRunning(false);
        if (result != null && result!.failed == 0) {
          controller.clear();
        }
      }
    }
    if (!context.mounted ||
        revision != controller.revision ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final message = result == null
        ? ht('hCreatorOperationBusy')
        : ht('hCreatorImportSummary', [
            result!.added,
            result!.existing,
            result!.invalid,
            result!.failed,
          ]);
    showWowToast(
      context,
      result != null && result!.failed > 0
          ? '$message · ${sourceError(result!.outcomes.firstWhere((item) => item.error != null).error!)}'
          : message,
      tone: WowToastTone.error,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    HostStrings.bind(context);
    final library = ref.watch(creatorLibraryProvider).asData?.value;
    final activity = ref.watch(libraryActivityProvider(registry));
    final listenable = library == null
        ? activity
        : Listenable.merge([library, activity]);

    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final service = library == null
            ? null
            : registry.creatorMapping(library);
        final selectable = [
          for (final creator in creators)
            selectableCreatorFromMap(instanceId, creator),
        ];
        final available = <String, SelectableCreator>{
          if (service != null)
            for (final item in selectable)
              if (item.payload is CreatorImportItem &&
                  _eligible(
                    item.payload as CreatorImportItem,
                    service,
                    activity,
                  ))
                item.key: item,
        };
        controller.reconcileAvailable(available);

        return CreatorSelectionHost(
          registry: registry,
          controller: controller,
          scopeKey: contextKey,
          scrollController: scrollController,
          canSelectPredicate: (creator) => available.containsKey(creator.key),
          allLoadedCreators: () => available.values.toList(growable: false),
          batchActionsBuilder: (ctx, selected) => [
            CreatorBatchAction(
              icon: Icons.person_add_alt,
              label: ht('hImportSelectedCreators'),
              busy: controller.running,
              enabled: service != null && selected.isNotEmpty,
              onPressed: (items) async {
                if (service == null) return;
                await _submitImport(ctx, service, activity, items);
              },
            ),
          ],
          child: child,
        );
      },
    );
  }
}
