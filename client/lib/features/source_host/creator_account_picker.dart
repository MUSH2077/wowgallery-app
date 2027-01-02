import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'creator_library_actions.dart';
import '../../core/host_strings.dart';
import '../../shared/widgets/wow_containers.dart';
import '../../plugins/creator_library.dart';
import '../../plugins/source_registry.dart';
import '../../plugins/source_capability_policy.dart';
import 'host_action_theme.dart';
import 'source_identity_icon.dart';
import 'gallery_creator_header.dart';
import 'creator_route_preview.dart';
import 'source_widgets.dart' show creatorPath, sourceError;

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
      instance.role != SourcePluginRole.content ||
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
  final policy = registry.capabilityPolicies.policyFor(account.instanceId);
  if (policy.isDomainDisabled(CapabilityDomain.creatorProfile) ||
      !policy.allowsOperation(description, 'creator') ||
      (description != null && !description.capabilities.supports('creator'))) {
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
    return matches(library.find(id)?.accounts ?? const [], registry);
  }

  bool matches(Iterable<CreatorAccount> accounts, SourceRegistry registry) {
    final selected = account;
    if (selected == null) return false;
    final current = accounts.where((a) => a.id == selected.id).firstOrNull;
    return current != null &&
        jsonEncode(current.toJson()) == jsonEncode(selected.toJson()) &&
        sourceContext == registry.browseSessionContext(selected.instanceId) &&
        creatorAccountUnavailableReason(current, registry) == null;
  }
}

Future<CreatorAccountChoice?> showCreatorAccountPicker(
  BuildContext context,
  CreatorLibraryStore? library,
  SourceRegistry registry,
  String? creatorId, {
  List<CreatorAccount> Function()? siteAccounts,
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
              registry.capabilityPolicies,
              registry.gallery,
              if (profileChanges != null) profileChanges,
            ]),
            builder: (context, _) {
              final creator = creatorId == null
                  ? null
                  : library?.find(creatorId);
              final accounts =
                  siteAccounts?.call() ??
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

/// A profile can name a different account on the same site, or an
/// unambiguous target on another site. Never guess between signed-in instances.
CreatorAccount? declaredCreatorAccount(
  SourceRegistry registry,
  SourceInstance origin,
  Map<String, dynamic> account,
) {
  final rawId = account['lookupKey'] ?? account['id'];
  if (rawId is! String && rawId is! int) return null;
  final id = '$rawId'.trim();
  final instance = account['instanceId'];
  final site = account['sourceId'];
  if (id.isEmpty || id == 'null' || (instance == null && site == null)) {
    return null;
  }
  final candidates = registry.store.instances.where((source) {
    if (source.role != SourcePluginRole.content) return false;
    if (site != null && site != (source.sourceId ?? source.pluginId)) {
      return false;
    }
    if (instance != null) return source.id == instance;
    return site != (origin.sourceId ?? origin.pluginId) ||
        source.id == origin.id;
  }).toList();
  if (candidates.length != 1) return null;
  final target = candidates.single;
  return CreatorAccount.fromJson({
    'id': jsonEncode([target.id, id]),
    'instanceId': target.id,
    'creatorId': id,
    'name': account['name'] ?? id,
  });
}

class CreatorSiteSwitcher extends StatelessWidget {
  const CreatorSiteSwitcher({
    required this.registry,
    required this.library,
    required this.accounts,
    this.instanceId,
    super.key,
  });

  final SourceRegistry registry;
  final CreatorLibraryStore? library;
  final Iterable<CreatorAccount> Function() accounts;
  final String? instanceId;

  List<CreatorAccount> _targets() {
    final seen = <(String, String)>{};
    return [
      for (final account in accounts())
        if (account.bound &&
            account.status == 'ready' &&
            registry.accountAccessFailure(account.instanceId) == null &&
            creatorAccountUnavailableReason(account, registry) == null &&
            seen.add((account.instanceId, account.creatorId)))
          account,
    ];
  }

  Future<void> _open(BuildContext context) async {
    final choice = await showCreatorAccountPicker(
      context,
      library,
      registry,
      null,
      siteAccounts: _targets,
    );
    if (!context.mounted ||
        choice?.account == null ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    if (!choice!.matches(_targets(), registry)) {
      throw FormatException(ht('hCreatorLinkChanged'));
    }
    final account = choice.account!;
    await context.push(
      creatorPath(account.instanceId, account.creatorId),
      extra: CreatorRoutePreview.capture(
        registry: registry,
        ref: CreatorRef(account.instanceId, account.creatorId),
        creator: {'id': account.creatorId, 'displayName': account.name},
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      library,
      registry.store,
      registry.capabilityPolicies,
      registry.gallery,
    ]),
    builder: (context, _) {
      if (_targets().isEmpty) return const SizedBox.shrink();
      return HostActionTheme(
        child: WowGlassSurface(
          borderRadius: BorderRadius.circular(24),
          child: SizedBox.square(
            dimension: kMinInteractiveDimension,
            child: IconButton(
              key: const ValueKey('creator-site-orb'),
              tooltip: ht('hCreatorSiteAccounts'),
              padding: EdgeInsets.zero,
              onPressed: () => creatorUiAction(context, () => _open(context)),
              icon: Stack(
                children: [
                  if (instanceId case final id?)
                    SourceIdentityIcon(id, size: 36, circular: true)
                  else
                    const SourceIdentityIcon.branding(
                      null,
                      size: 36,
                      circular: true,
                    ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: CircleAvatar(
                      radius: 9,
                      backgroundColor: HostTheme.of(
                        context,
                      ).colorScheme.primary,
                      child: Icon(
                        Icons.swap_horiz_rounded,
                        size: 16,
                        color: HostTheme.of(context).colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
