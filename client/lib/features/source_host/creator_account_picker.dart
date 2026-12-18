import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/source_registry.dart';
import '../../shared/widgets/host_action_theme.dart';
import 'source_identity_icon.dart';
import 'gallery_creator_header.dart';
import 'source_widgets.dart' show sourceError;

GalleryCreatorImage creatorAccountImage(
  CreatorAccount? account,
  CreatorImageKind kind,
  SourceRegistry registry, {
  Map<String, dynamic>? profile,
  Object? error,
  Object? mediaError,
  String? requestContext,
}) {
  final instance = registry.store.instances
      .where((s) => s.id == account?.instanceId)
      .firstOrNull;
  final reason = account == null
      ? ht('hCreatorNoSiteAccounts')
      : creatorAccountUnavailableReason(account, registry);
  final data = reason == null && error == null && profile != null
      ? profile
      : const <String, dynamic>{};
  final image = GalleryCreatorImage(
    account?.ref,
    data,
    sourceName: instance?.name,
  );
  final status =
      reason ??
      (error == null ? null : sourceError(error)) ??
      (mediaError == null ? null : creatorImageFailureReason(mediaError)) ??
      (profile == null
          ? ht('hCreatorProfileLoading')
          : image.hasMedia(
              kind == CreatorImageKind.avatar ? 'avatar' : 'background',
            )
          ? null
          : ht(
              kind == CreatorImageKind.avatar
                  ? 'hCreatorNoAvatar'
                  : 'hCreatorNoHeader',
            ));
  return GalleryCreatorImage(
    account?.ref,
    data,
    status: status,
    sourceName: instance?.name,
    requestContext: requestContext,
  );
}

String? creatorAccountUnavailableReason(
  CreatorAccount account,
  SourceRegistry registry,
) {
  if (!account.bound) return ht('hPublicLinkNotLinked220');
  final instance = registry.store.instances
      .where((s) => s.id == account.instanceId)
      .firstOrNull;
  if (instance == null ||
      !instance.enabled ||
      !registry.packages.isEnabled(instance.pluginId)) {
    return ht('hSourceDisabledOrRemovedLinksRetained311');
  }
  if (account.status == 'conflict') {
    return ht('hAccountOwnershipConflictResolveIt633');
  }
  if (account.status == 'identity_changed') {
    return ht('hProfilePointsToADifferentAccountOriginal669');
  }
  final description = registry.cachedDescription(account.instanceId);
  if (description != null && !description.capabilities.supports('creator')) {
    return ht('hCreatorDetailsUnsupported');
  }
  return null;
}

class CreatorAccountChoice {
  const CreatorAccountChoice(this.account, this.sourceContext);
  final CreatorAccount? account;
  final String? sourceContext;
  bool isCurrent(
    CreatorLibraryStore library,
    SourceRegistry registry,
    String id,
  ) {
    final selected = account;
    if (selected == null) return library.find(id) != null;
    final current = library
        .find(id)
        ?.accounts
        .where((a) => a.id == selected.id)
        .firstOrNull;
    return current != null &&
        jsonEncode(current.toJson()) == jsonEncode(selected.toJson()) &&
        sourceContext == registry.browseSessionContext(selected.instanceId) &&
        creatorAccountUnavailableReason(current, registry) == null;
  }
}

Future<CreatorAccountChoice?> showCreatorAccountPicker(
  BuildContext context,
  CreatorLibraryStore library,
  SourceRegistry registry,
  String creatorId, {
  CreatorImageKind? imageKind,
  Listenable? profileChanges,
  String? Function(CreatorAccount)? imageStatus,
}) async {
  ModalRoute<dynamic>? sheetRoute;
  final choice = await showWowFormSheet<CreatorAccountChoice>(
    context: context,
    builder: (context) {
      sheetRoute = ModalRoute.of(context);
      return Theme(
        data: HostTheme.of(context),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .72,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              library,
              registry.store,
              registry.gallery,
              if (profileChanges != null) profileChanges,
            ]),
            builder: (context, _) {
              final creator = library.find(creatorId);
              final accounts =
                  creator?.accounts.where((a) => a.bound).toList() ??
                  <CreatorAccount>[];
              final selected = imageKind == null
                  ? null
                  : creator?.imageAccount(imageKind)?.id;
              final explicit = imageKind == CreatorImageKind.avatar
                  ? creator?.avatarAccountId
                  : creator?.headerAccountId;
              return Column(
                children: [
                  ListTile(
                    title: Text(
                      ht(switch (imageKind) {
                        CreatorImageKind.avatar => 'hCreatorSelectAvatarSource',
                        CreatorImageKind.header => 'hCreatorSelectHeaderSource',
                        null => 'hCreatorSiteAccounts',
                      }),
                    ),
                  ),
                  if (imageKind != null && creator != null)
                    ListTile(
                      leading: const Icon(Icons.restore),
                      title: Text(ht('hMixedRestoreDefaults')),
                      subtitle: Text(ht('hCreatorFollowPrimaryImage')),
                      selected: explicit == null,
                      onTap: () => Navigator.pop(
                        context,
                        const CreatorAccountChoice(null, null),
                      ),
                    ),
                  const Divider(height: 1),
                  Expanded(
                    child: accounts.isEmpty
                        ? Center(child: Text(ht('hCreatorNoSiteAccounts')))
                        : ListView(
                            children: [
                              for (final account in accounts)
                                _CreatorAccountTile(
                                  account: account,
                                  registry: registry,
                                  selected: selected == account.id,
                                  status: imageKind == null
                                      ? null
                                      : imageStatus?.call(account),
                                ),
                            ],
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
  );
  // pop's result completes before the route becomes current again.
  await sheetRoute?.completed;
  return choice;
}

class _CreatorAccountTile extends StatelessWidget {
  const _CreatorAccountTile({
    required this.account,
    required this.registry,
    required this.selected,
    this.status,
  });
  final CreatorAccount account;
  final SourceRegistry registry;
  final bool selected;
  final String? status;
  @override
  Widget build(BuildContext context) {
    final reason = creatorAccountUnavailableReason(account, registry);
    final instance = registry.store.instances
        .where((s) => s.id == account.instanceId)
        .firstOrNull;
    return ListTile(
      leading: account.bound
          ? SourceIdentityIcon(account.instanceId, enabled: reason == null)
          : const Icon(Icons.link),
      title: Text(
        account.name.trim().isNotEmpty
            ? account.name.trim()
            : account.creatorId.isNotEmpty
            ? account.creatorId
            : account.url,
      ),
      subtitle: Text(
        [
          if (instance != null) instance.name,
          if (reason != null) reason else if (status != null) status!,
        ].join('\n'),
      ),
      trailing: selected ? const Icon(Icons.check) : null,
      enabled: reason == null,
      selected: selected,
      onTap: reason == null
          ? () => Navigator.pop(
              context,
              CreatorAccountChoice(
                account,
                registry.browseSessionContext(account.instanceId),
              ),
            )
          : null,
    );
  }
}

class MixedCreatorSwitchButton extends StatelessWidget {
  const MixedCreatorSwitchButton({required this.onPressed, super.key});
  final VoidCallback onPressed;

  static double widthFor(BuildContext context) {
    final theme = HostTheme.of(context);
    final painter = TextPainter(
      text: TextSpan(
        text: ht('hMixedCreatorLabel'),
        style:
            theme.filledButtonTheme.style?.textStyle?.resolve({}) ??
            theme.textTheme.labelLarge,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    try {
      painter.layout();
      // Horizontal padding, identity icon, two gaps and the expand icon.
      return (painter.width + 74).clamp(112, 144).toDouble();
    } finally {
      painter.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => HostActionTheme(
    child: Tooltip(
      message: ht('hCreatorSiteAccounts'),
      child: FilledButton.tonal(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SourceIdentityIcon.branding(null, size: 24),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                ht('hMixedCreatorLabel'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 20),
          ],
        ),
      ),
    ),
  );
}
