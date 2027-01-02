import 'package:flutter/material.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import '../../core/host_strings.dart';
import '../../plugins/source_bottom_bar_policy.dart';
import 'primary_navigation.dart';
import 'source_widgets.dart' show sourceNavigationIcon;
import 'surface/source_surface_host.dart';

/// Concrete, validated bottom bar tab resolved for one source instance.
@immutable
class ResolvedSourceBottomTab {
  const ResolvedSourceBottomTab({
    required this.slot,
    required this.label,
    required this.icon,
    this.section,
    this.destinationId,
    this.entryId,
  });

  final SourceBottomBarSlot slot;
  final String label;
  final IconData icon;
  final String? section;
  final String? destinationId;
  final String? entryId;

  String get id => slot.id;
  bool get isSettings => slot.isSettings;
  bool get isLocal => slot.isLocal;
}

/// Complete resolution output for a source instance's internal bottom bar.
@immutable
class ResolvedSourceBottomBar {
  const ResolvedSourceBottomBar({
    required this.tabs,
    required this.hasSettingsTab,
  });

  final List<ResolvedSourceBottomTab> tabs;
  final bool hasSettingsTab;

  /// Auto-hide the bottom navigation bar when only 0 or 1 tab remains so
  /// viewport space is maximized.
  bool get showBottomBar => tabs.length > 1;

  /// Surface a compact AppBar settings shortcut whenever the user removed
  /// the Settings tab from the bottom bar (zero-lockout invariant).
  bool get needsAppBarSettingsShortcut => !hasSettingsTab;
}

/// Candidate entry displayed in the Bottom Bar Studio's Component Library.
@immutable
class BottomBarCandidate {
  const BottomBarCandidate({
    required this.slot,
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.available,
    required this.category,
  });

  final SourceBottomBarSlot slot;
  final String label;
  final String subtitle;
  final IconData icon;
  final bool available;

  /// `'section'`, `'destination'`, `'entry'`, or `'host'`
  final String category;
}

/// Pure resolver combining an effective [SourceDescription] with a per-instance
/// [SourceBottomBarConfig] to yield 1..5 safe, capability-synced bottom tabs.
abstract final class SourceBottomBarResolver {
  static IconData _iconForDestination(SourceDestination dest) =>
      sourceNavigationIcon(dest.icon);

  static IconData _iconForEntry(Map<String, dynamic> entry) {
    final icon = entry['icon'];
    if (icon is String && icon.isNotEmpty) return sourceNavigationIcon(icon);
    return Icons.dynamic_feed_outlined;
  }

  /// Smart default slots when the user has not customized the bottom bar:
  /// omits empty remote sections (e.g. no dead Activity/Personal tabs on
  /// Device/SMB/WebDAV/Danbooru) while keeping Local + Settings.
  static List<SourceBottomBarSlot> defaultSlots(
    SourceDescription? effectiveDescription,
  ) {
    final slots = <SourceBottomBarSlot>[];
    if (effectiveDescription == null) {
      return [
        SourceBottomBarSlot.section('browse'),
        SourceBottomBarSlot.section('local'),
        SourceBottomBarSlot.section('settings'),
      ];
    }
    final browseSections = <String>{
      for (final d in effectiveDescription.navigation.destinations)
        if (d.kind == 'browse') d.section,
    };
    for (final section in const ['browse', 'activity', 'personal']) {
      if (browseSections.contains(section)) {
        slots.add(SourceBottomBarSlot.section(section));
      }
    }
    if (slots.isEmpty && effectiveDescription.capabilities.entries.isNotEmpty) {
      slots.add(SourceBottomBarSlot.section('browse'));
    }
    slots.add(SourceBottomBarSlot.section('local'));
    slots.add(SourceBottomBarSlot.section('settings'));
    return slots.take(kMaxSourceBottomBarSlots).toList();
  }

  /// Resolves [config] against [effectiveDescription] so disabled capabilities
  /// automatically prune dependent tabs and never produce invalid routes.
  static ResolvedSourceBottomBar resolve(
    SourceDescription? effectiveDescription,
    SourceBottomBarConfig config,
  ) {
    final sourceSlots = config.customized
        ? config.slots
        : defaultSlots(effectiveDescription);

    final tabs = <ResolvedSourceBottomTab>[];
    final seenIds = <String>{};

    for (final slot in sourceSlots) {
      if (tabs.length >= kMaxSourceBottomBarSlots) break;
      if (!seenIds.add(slot.id)) continue;
      final resolved = _resolveSlot(effectiveDescription, slot);
      if (resolved != null) tabs.add(resolved);
    }

    // Safety fallback: never leave the shell with 0 tabs.
    if (tabs.isEmpty) {
      tabs.add(
        ResolvedSourceBottomTab(
          slot: SourceBottomBarSlot.section('settings'),
          label: sourcePrimaryLabel('settings'),
          icon: sourcePrimaryIcon('settings'),
          section: 'settings',
        ),
      );
    }

    final hasSettings = tabs.any((t) => t.isSettings);
    return ResolvedSourceBottomBar(tabs: tabs, hasSettingsTab: hasSettings);
  }

  static ResolvedSourceBottomTab? _resolveSlot(
    SourceDescription? desc,
    SourceBottomBarSlot slot,
  ) {
    switch (slot.kind) {
      case SourceBottomBarSlotKind.section:
        if (slot.targetId == 'local') {
          return ResolvedSourceBottomTab(
            slot: slot,
            label: slot.customLabel ?? ht('hSourceLocal'),
            icon: sourcePrimaryIcon('local'),
            section: 'local',
          );
        }
        if (slot.targetId == 'settings') {
          return ResolvedSourceBottomTab(
            slot: slot,
            label: slot.customLabel ?? ht('hSettings433'),
            icon: sourcePrimaryIcon('settings'),
            section: 'settings',
          );
        }
        if (!const {'browse', 'activity', 'personal'}.contains(slot.targetId)) {
          return null;
        }
        if (desc != null &&
            !desc.navigation.destinations.any(
              (d) => d.kind == 'browse' && d.section == slot.targetId,
            )) {
          // If browse has no explicit destination yet still has entries, allow browse.
          if (!(slot.targetId == 'browse' &&
              desc.capabilities.entries.isNotEmpty)) {
            return null;
          }
        }
        return ResolvedSourceBottomTab(
          slot: slot,
          label: slot.customLabel ?? sourcePrimaryLabel(slot.targetId),
          icon: sourcePrimaryIcon(slot.targetId),
          section: slot.targetId,
        );

      case SourceBottomBarSlotKind.destination:
        if (desc == null) return null;
        final dest = desc.navigation.destinations
            .where((d) => d.kind == 'browse' && d.id == slot.targetId)
            .firstOrNull;
        if (dest == null) return null;
        return ResolvedSourceBottomTab(
          slot: slot,
          label: slot.customLabel ?? dest.label,
          icon: _iconForDestination(dest),
          section: dest.section,
          destinationId: dest.id,
        );

      case SourceBottomBarSlotKind.entry:
        if (desc == null) return null;
        final entry = desc.capabilities.entries
            .where((e) => e['id'] == slot.targetId && e['enabled'] != false)
            .firstOrNull;
        if (entry == null) return null;
        final label = '${entry['label'] ?? entry['id']}';
        final ownerDest = desc.navigation.destinations
            .where(
              (d) => d.kind == 'browse' && d.entries.contains(slot.targetId),
            )
            .firstOrNull;
        return ResolvedSourceBottomTab(
          slot: slot,
          label: slot.customLabel ?? label,
          icon: _iconForEntry(entry),
          section: ownerDest?.section ?? 'browse',
          destinationId: ownerDest?.id,
          entryId: slot.targetId,
        );
    }
  }

  /// Picks the active tab ID matching incoming route parameters.
  static String matchSelectedTabId({
    required List<ResolvedSourceBottomTab> tabs,
    required SourceDescription? description,
    String? explicitSection,
    Map<String, String> parameters = const {},
    String? configuredStartDestination,
    String? configuredStartEntry,
    String? configuredStartSurface,
    String? savedDestination,
  }) {
    if (tabs.isEmpty) return 'sec:settings';

    // 1. Explicit host sections (/local or /settings).
    if (explicitSection == 'local' || explicitSection == 'settings') {
      final hit = tabs.where((t) => t.section == explicitSection).firstOrNull;
      if (hit != null) return hit.id;
    }

    // 2. Explicit custom tab ID (?tab=dst:xxx or ?tab=ent:xxx).
    final tabParam = parameters['tab'];
    if (tabParam != null && tabs.any((t) => t.id == tabParam)) {
      return tabParam;
    }

    String? tabForDestination(String? id) {
      if (id == null || id.isEmpty) return null;
      final pinned = tabs.where((t) => t.destinationId == id).firstOrNull;
      if (pinned != null) return pinned.id;
      final destination = description?.navigation.destinations
          .where((d) => d.id == id)
          .firstOrNull;
      if (destination == null) return null;
      return tabs
          .where(
            (t) =>
                t.slot.kind == SourceBottomBarSlotKind.section &&
                t.section == destination.section,
          )
          .firstOrNull
          ?.id;
    }

    // 3. Explicit entry parameter -> pinned entry, then owning destination/section.
    final entryParam = parameters['entry'];
    if (entryParam != null && entryParam.isNotEmpty) {
      final byEntry = tabs.where((t) => t.entryId == entryParam).firstOrNull;
      if (byEntry != null) return byEntry.id;
      final owner = description?.navigation.destinations
          .where((d) => d.entries.contains(entryParam))
          .firstOrNull;
      final tab = tabForDestination(owner?.id);
      if (tab != null) return tab;
    }

    // 4. Explicit destination parameter.
    final explicit = tabForDestination(parameters['destination']);
    if (explicit != null) return explicit;

    // 5. Explicit section parameter.
    final secParam = explicitSection ?? parameters['section'];
    if (secParam != null && secParam.isNotEmpty) {
      final bySec = tabs
          .where(
            (t) =>
                t.slot.kind == SourceBottomBarSlotKind.section &&
                t.section == secParam,
          )
          .firstOrNull;
      if (bySec != null) return bySec.id;
      final anyInSec = tabs.where((t) => t.section == secParam).firstOrNull;
      if (anyInSec != null) return anyInSec.id;
    }

    // 6. Skip destinations that were removed or disabled by policy.
    String? tabForEntry(String? entryId) {
      if (entryId == null || entryId.isEmpty) return null;
      final byEntry = tabs.where((t) => t.entryId == entryId).firstOrNull;
      if (byEntry != null) return byEntry.id;
      final owner = description?.navigation.destinations
          .where((d) => d.kind == 'browse' && d.entries.contains(entryId))
          .firstOrNull;
      return tabForDestination(owner?.id);
    }

    if (configuredStartSurface != null && configuredStartSurface.isNotEmpty) {
      final surface = resolveDeclaredSurfaces(
        description,
      ).where((s) => s.surfaceId == configuredStartSurface).firstOrNull;
      if (surface != null) {
        return tabForEntry(surface.entryId) ??
            tabForDestination(surface.destinationId) ??
            tabs
                .where(
                  (t) =>
                      t.slot.kind == SourceBottomBarSlotKind.section &&
                      t.section == 'browse',
                )
                .firstOrNull
                ?.id ??
            tabs.where((t) => !t.isLocal && !t.isSettings).firstOrNull?.id ??
            tabs.first.id;
      }
    }

    return tabForEntry(configuredStartEntry) ??
        tabForDestination(configuredStartDestination) ??
        tabForDestination(description?.navigation.startDestination) ??
        tabForDestination(savedDestination) ??
        tabs.first.id;
  }

  /// Enumerates all candidate tabs for the Bottom Bar Studio palette by
  /// comparing [rawDescription] (all possible entries) against
  /// [effectiveDescription] (currently enabled under Capability Policy).
  static List<BottomBarCandidate> candidates({
    required SourceDescription rawDescription,
    required SourceDescription effectiveDescription,
    required bool isZh,
  }) {
    final result = <BottomBarCandidate>[];
    final seen = <String>{};

    void add(BottomBarCandidate c) {
      if (seen.add(c.slot.id)) result.add(c);
    }

    // 1. Aggregate sections declared by plugin
    final rawSections = {
      for (final d in rawDescription.navigation.destinations)
        if (d.kind == 'browse') d.section,
    };
    final effSections = {
      for (final d in effectiveDescription.navigation.destinations)
        if (d.kind == 'browse') d.section,
    };
    for (final section in const ['browse', 'activity', 'personal']) {
      if (!rawSections.contains(section)) continue;
      add(
        BottomBarCandidate(
          slot: SourceBottomBarSlot.section(section),
          label: sourcePrimaryLabel(section),
          subtitle: isZh ? '聚合分区' : 'Section',
          icon: sourcePrimaryIcon(section),
          available: effSections.contains(section),
          category: 'section',
        ),
      );
    }

    // 2. Plugin-declared destinations (promotable directly to bottom bar!)
    final effDestIds = {
      for (final d in effectiveDescription.navigation.destinations)
        if (d.kind == 'browse') d.id,
    };
    for (final dest in rawDescription.navigation.destinations) {
      if (dest.kind != 'browse') continue;
      add(
        BottomBarCandidate(
          slot: SourceBottomBarSlot.destination(dest.id),
          label: dest.label,
          subtitle: isZh
              ? '直达栏目 · ${sourcePrimaryLabel(dest.section)}'
              : 'Pinned Tab · ${sourcePrimaryLabel(dest.section)}',
          icon: _iconForDestination(dest),
          available: effDestIds.contains(dest.id),
          category: 'destination',
        ),
      );
    }

    // 3. Individual browse entries (promotable when plugin has >1 entry)
    if (rawDescription.capabilities.entries.length > 1) {
      final effEntryIds = {
        for (final e in effectiveDescription.capabilities.entries)
          if (e['enabled'] != false && e['id'] is String) e['id'] as String,
      };
      for (final entry in rawDescription.capabilities.entries) {
        final id = entry['id'];
        if (id is! String) continue;
        final label = '${entry['label'] ?? id}';
        add(
          BottomBarCandidate(
            slot: SourceBottomBarSlot.entry(id),
            label: label,
            subtitle: isZh ? '直达单流 · $id' : 'Direct Entry · $id',
            icon: _iconForEntry(entry),
            available: effEntryIds.contains(id),
            category: 'entry',
          ),
        );
      }
    }

    // 4. Host-owned local & settings tabs
    add(
      BottomBarCandidate(
        slot: SourceBottomBarSlot.section('local'),
        label: ht('hSourceLocal'),
        subtitle: isZh ? '本来源本地缓存、收藏与历史' : 'Local records for this source',
        icon: sourcePrimaryIcon('local'),
        available: true,
        category: 'host',
      ),
    );
    add(
      BottomBarCandidate(
        slot: SourceBottomBarSlot.section('settings'),
        label: ht('hSettings433'),
        subtitle: isZh
            ? '移除后将在顶栏自动保留设置入口'
            : 'AppBar shortcut shown automatically if removed',
        icon: sourcePrimaryIcon('settings'),
        available: true,
        category: 'host',
      ),
    );

    return result;
  }
}
