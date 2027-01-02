import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';

enum ActionDomain { media, site, library, external, moderation }

enum ActionTier { primary, secondary, overflow }

class WowActionEntry {
  const WowActionEntry({
    required this.id,
    required this.label,
    required this.icon,
    required this.domain,
    required this.tier,
    this.value,
    this.subtitle,
    this.enabled = true,
    this.selected = false,
    this.destructive = false,
    this.buttonKey,
  });

  final String id;
  final String label;
  final Widget icon;
  final ActionDomain domain;
  final ActionTier tier;
  final Object? value;
  final String? subtitle;
  final bool enabled;
  final bool selected;
  final bool destructive;
  final Key? buttonKey;
}

class ActionDomainGroup {
  const ActionDomainGroup({required this.domain, required this.items});

  final ActionDomain domain;
  final List<WowActionEntry> items;
}

class ResolvedPeekActions {
  const ResolvedPeekActions({
    required this.primary,
    required this.overflowGroups,
  });

  final List<WowActionEntry> primary;
  final List<ActionDomainGroup> overflowGroups;

  bool get hasOverflow => overflowGroups.any((group) => group.items.isNotEmpty);
}

/// Deep module compiling heterogeneous host, plugin, and external actions into
/// tiered peek bars and domain-grouped action sheets.
abstract final class ActionSurfaceResolver {
  static const _domainOrder = [
    ActionDomain.media,
    ActionDomain.site,
    ActionDomain.library,
    ActionDomain.external,
    ActionDomain.moderation,
  ];

  static ActionDomain domainForId(String id) {
    if (id == 'open-details' ||
        id == 'edit' ||
        id == 'download' ||
        id == 'share') {
      return ActionDomain.media;
    }
    if (id.startsWith('interaction:') ||
        id == 'favorite' ||
        id == 'replies' ||
        id == 'favorite-group') {
      return ActionDomain.site;
    }
    if (id == 'host-remove' || id.startsWith('block-')) {
      return ActionDomain.moderation;
    }
    if (id.startsWith('external:')) {
      return ActionDomain.external;
    }
    if (id.startsWith('host-') || id == 'local-favorite') {
      return ActionDomain.library;
    }
    return ActionDomain.media;
  }

  static bool isDestructiveId(String id) =>
      id == 'host-remove' || id.startsWith('block-');

  static ActionTier defaultTierForId(
    String id, {
    int siteInteractionIndex = 0,
  }) {
    if (id == 'open-details' ||
        id == 'host-import' ||
        id == 'local-favorite' ||
        id == 'host-creator' ||
        id == 'favorite') {
      return ActionTier.primary;
    }
    if (id == 'host-star') {
      return ActionTier.overflow;
    }
    if (id.startsWith('interaction:')) {
      return siteInteractionIndex < 2
          ? ActionTier.primary
          : ActionTier.secondary;
    }
    if (id == 'edit' || id == 'download' || id == 'share') {
      return ActionTier.secondary;
    }
    if (isDestructiveId(id)) {
      return ActionTier.overflow;
    }
    return ActionTier.secondary;
  }

  static String domainTitle(ActionDomain domain) => switch (domain) {
    ActionDomain.media => ht('hActionGroupPrimary'),
    ActionDomain.site => ht('hActionGroupSite'),
    ActionDomain.library => ht('hActionGroupLibrary'),
    ActionDomain.external => ht('hActionGroupExternal'),
    ActionDomain.moderation => ht('hActionGroupModeration'),
  };

  /// Partitions [items] into a bounded primary strip (<= [maxPrimary]) and
  /// cleanly grouped overflow sections for [WowActionSheet].
  static ResolvedPeekActions resolvePeek({
    required List<WowActionEntry> items,
    SourceActionPolicy? policy,
    int maxPrimary = 5,
  }) {
    final chosen = <WowActionEntry>[];
    final chosenIds = <String>{};

    void take(WowActionEntry entry) {
      if (chosen.length >= maxPrimary || !chosenIds.add(entry.id)) return;
      chosen.add(entry);
    }

    // 1. Always keep open-details first when provided.
    for (final entry in items) {
      if (entry.id == 'open-details') take(entry);
    }

    // 2. Respect plugin-declared primary order if present.
    final preferred = policy?.primaryOrder ?? const <String>[];
    for (final id in preferred) {
      for (final entry in items) {
        if (entry.id == id && !entry.destructive) {
          take(entry);
        }
      }
    }

    // 3. Fill remaining primary slots from primary-tier actions.
    for (final entry in items) {
      if (entry.tier == ActionTier.primary && !entry.destructive) {
        take(entry);
      }
    }

    // 4. Fill any leftover primary slot with media actions (edit/download/share).
    if (chosen.length < maxPrimary) {
      for (final entry in items) {
        if (entry.domain == ActionDomain.media && !entry.destructive) {
          take(entry);
        }
      }
    }

    // 5. On local-only / missing-source cards with spare primary slots, keep
    // reversible library removal directly reachable while moderation stays in overflow.
    if (chosen.length < maxPrimary) {
      for (final entry in items) {
        if (entry.id == 'host-remove') {
          take(entry);
        }
      }
    }

    final remaining = items.where((e) => !chosenIds.contains(e.id)).toList();
    return ResolvedPeekActions(
      primary: chosen,
      overflowGroups: groupByDomain(remaining),
    );
  }

  static List<ActionDomainGroup> groupByDomain(List<WowActionEntry> items) {
    final buckets = <ActionDomain, List<WowActionEntry>>{};
    for (final item in items) {
      buckets.putIfAbsent(item.domain, () => []).add(item);
    }
    return [
      for (final domain in _domainOrder)
        if (buckets[domain]?.isNotEmpty == true)
          ActionDomainGroup(domain: domain, items: buckets[domain]!),
    ];
  }
}
