import 'package:flutter/foundation.dart';

/// Stable ID and default name for the built-in Recycle Bin ("回收站") group
/// provided in both the Work Library and the Creator Library.
const String kRecycleBinGroupId = 'builtin_recycle_bin';
const String kRecycleBinGroupName = '回收站';

/// Stable sentinel ID and name for the built-in Starred ("星标") system group
/// synced automatically with `starred` state in both libraries.
const String kStarredGroupId = 'builtin_starred';
const String kStarredGroupName = '星标';

/// An ordinary membership with a stable, protected root in each library.
/// Loading an older library must never appropriate a user-defined group.
const String kWatchLaterGroupId = 'builtin_watch_later';
const String kWatchLaterGroupName = '稍后再看';

Map<String, String> missingDefaultGroups(
  Map<String, String> groups,
  Map<String, String> parents,
) {
  if (groups.containsKey(kRecycleBinGroupId) &&
      groups.containsKey(kWatchLaterGroupId)) {
    return const {};
  }
  final tree = GroupTree(groups, parents);
  return {
    for (final entry in const {
      kWatchLaterGroupId: kWatchLaterGroupName,
      kRecycleBinGroupId: kRecycleBinGroupName,
    }.entries)
      if (!groups.containsKey(entry.key) &&
          !tree.hasDuplicateSiblingName(entry.value, null) &&
          !(entry.key == kWatchLaterGroupId &&
              tree.hasDuplicateSiblingName('Watch later', null)))
        entry.key: entry.value,
  };
}

/// Whether [id] identifies the built-in Recycle Bin group.
bool isRecycleBinGroupId(String id) => id == kRecycleBinGroupId;

/// Whether [id] identifies the built-in Starred system group.
bool isStarredGroupId(String id) => id == kStarredGroupId;

/// Whether [id] is any built-in system group (cannot be renamed, deleted,
/// moved, or assigned as the user's default intake group).
bool isBuiltInSystemGroupId(String id) =>
    isRecycleBinGroupId(id) || isStarredGroupId(id) || id == kWatchLaterGroupId;

/// Default number of days items remain in the Recycle Bin before automatic purge.
const int kDefaultRecycleBinRetentionDays = 30;

/// Supported user-selectable retention options (`0` disables auto-purge).
const List<int> kRecycleBinRetentionOptions = [7, 14, 30, 60, 90, 0];

/// Normalizes a persisted retention-days value (`0` = never auto-purge).
int sanitizeRecycleBinRetentionDays(Object? raw) {
  if (raw is int && raw >= 0 && raw <= 3650) return raw;
  if (raw is num) {
    final v = raw.toInt();
    if (v >= 0 && v <= 3650) return v;
  }
  return kDefaultRecycleBinRetentionDays;
}

/// Parses an ISO-8601 `trashedAt` timestamp safely.
DateTime? parseTrashedAt(String? raw) =>
    raw == null || raw.isEmpty ? null : DateTime.tryParse(raw)?.toUtc();

/// Returns whether a Recycle Bin item stamped at [trashedAt] has exceeded
/// [retentionDays] relative to [now]. When `retentionDays <= 0`, auto-purge is
/// disabled and this always returns `false`.
bool isRecycleBinItemExpired(
  String? trashedAt,
  int retentionDays, {
  DateTime? now,
}) {
  if (retentionDays <= 0) return false;
  final at = parseTrashedAt(trashedAt);
  if (at == null) return false;
  final cutoff = (now ?? DateTime.now()).toUtc().subtract(
    Duration(days: retentionDays),
  );
  return !at.isAfter(cutoff);
}

/// A flattened node in a hierarchical group tree.
@immutable
class GroupTreeNode {
  const GroupTreeNode({
    required this.id,
    required this.name,
    required this.parentId,
    required this.depth,
  });

  final String id;
  final String name;
  final String? parentId;
  final int depth;
}

/// Pure, cycle-safe hierarchical group tree built from `(names, parents)` maps.
///
/// Shared by both the host Work Library (`LocalFavoriteStore`) and the host
/// Creator Library (`CreatorLibraryStore`) so nested grouping behaves
/// identically everywhere.
class GroupTree {
  GroupTree(Map<String, String> names, Map<String, String> rawParents)
    : names = Map.unmodifiable(names),
      parents = _sanitizeParents(names, rawParents);

  final Map<String, String> names;
  final Map<String, String> parents;

  static Map<String, String> _sanitizeParents(
    Map<String, String> names,
    Map<String, String> rawParents,
  ) {
    final clean = <String, String>{};
    for (final entry in rawParents.entries) {
      final child = entry.key;
      final parent = entry.value;
      if (child == parent) continue;
      if (!names.containsKey(child) || !names.containsKey(parent)) continue;
      // Reject cycles by walking ancestors.
      final seen = <String>{child};
      String? cursor = parent;
      var cyclic = false;
      while (cursor != null) {
        if (!seen.add(cursor)) {
          cyclic = true;
          break;
        }
        cursor = rawParents[cursor];
      }
      if (!cyclic) clean[child] = parent;
    }
    return Map.unmodifiable(clean);
  }

  bool get isEmpty => names.isEmpty;
  bool get isNotEmpty => names.isNotEmpty;

  String? parentOf(String id) => parents[id];

  /// Direct children of [parentId] (`null` returns top-level root groups).
  List<String> childrenOf(String? parentId) => [
    for (final id in names.keys)
      if (parents[id] == parentId) id,
  ];

  List<String> get roots => childrenOf(null);

  /// Returns the path from top-level root down to [id] (inclusive).
  List<String> ancestorsOf(String id) {
    if (!names.containsKey(id)) return const [];
    final chain = <String>[];
    final seen = <String>{};
    String? cursor = id;
    while (cursor != null && names.containsKey(cursor) && seen.add(cursor)) {
      chain.add(cursor);
      cursor = parents[cursor];
    }
    return chain.reversed.toList(growable: false);
  }

  /// Returns all nested descendant IDs below [id] (excluding [id] itself).
  Set<String> descendantsOf(String id) {
    if (!names.containsKey(id)) return const {};
    final result = <String>{};
    final queue = <String>[id];
    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      for (final child in childrenOf(current)) {
        if (result.add(child)) {
          queue.add(child);
        }
      }
    }
    return result;
  }

  /// Returns [id] plus all its nested descendants.
  Set<String> subtreeOf(String id) =>
      names.containsKey(id) ? {id, ...descendantsOf(id)} : const {};

  /// Returns all IDs belonging to the Recycle Bin subtree (including
  /// [kRecycleBinGroupId] itself and any nested sub-groups created under it).
  Set<String> get recycleBinIds => names.containsKey(kRecycleBinGroupId)
      ? subtreeOf(kRecycleBinGroupId)
      : const {kRecycleBinGroupId};

  /// Whether [id] is the Recycle Bin itself or a nested subgroup under it.
  bool isInRecycleBinSubtree(String id) =>
      isRecycleBinGroupId(id) || recycleBinIds.contains(id);

  /// Whether any group ID in [groupIds] places an item in the Recycle Bin.
  bool containsRecycleBin(Iterable<String> groupIds) =>
      groupIds.any(isInRecycleBinSubtree);

  /// Expands any selected group IDs to include all nested sub-groups so
  /// filtering by a parent group naturally includes items in its sub-groups.
  /// Empty string `''` (representing uncategorized) is preserved verbatim.
  Set<String> expandSelection(Iterable<String> selectedIds) {
    final expanded = <String>{};
    for (final id in selectedIds) {
      if (id.isEmpty) {
        expanded.add('');
      } else if (names.containsKey(id)) {
        expanded.add(id);
        expanded.addAll(descendantsOf(id));
      }
    }
    return expanded;
  }

  /// Human-readable hierarchical path, e.g. `插画 / 原神 / 角色`.
  String pathOf(String id, {String separator = ' / '}) =>
      ancestorsOf(id).map((node) => names[node] ?? node).join(separator);

  /// Whether [id] can safely be moved under [nextParentId] without creating a cycle.
  bool canReparent(String id, String? nextParentId) {
    if (!names.containsKey(id)) return false;
    if (nextParentId == null) return true;
    if (!names.containsKey(nextParentId)) return false;
    if (nextParentId == id) return false;
    return !descendantsOf(id).contains(nextParentId);
  }

  /// Checks whether a sibling under [parentId] already uses [candidateName].
  bool hasDuplicateSiblingName(
    String candidateName,
    String? parentId, {
    String? exceptId,
  }) {
    final normalized = candidateName.trim().toLowerCase();
    for (final siblingId in childrenOf(parentId)) {
      if (siblingId == exceptId) continue;
      if ((names[siblingId] ?? '').toLowerCase() == normalized) return true;
    }
    return false;
  }

  /// Depth-first flattened list of all nodes for indented pickers & tree sheets.
  List<GroupTreeNode> flatten() {
    final result = <GroupTreeNode>[];
    void visit(String? parentId, int depth) {
      for (final id in childrenOf(parentId)) {
        result.add(
          GroupTreeNode(
            id: id,
            name: names[id]!,
            parentId: parentId,
            depth: depth,
          ),
        );
        visit(id, depth + 1);
      }
    }

    visit(null, 0);
    return result;
  }
}
