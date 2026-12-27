import 'dart:convert';

import 'package:source_plugin_sdk/source_plugin_sdk.dart';

String associationWorkKey(WorkRef ref) => jsonEncode(ref.toJson());
String associationAssetKey(AssetRef ref) =>
    jsonEncode([ref.work.instanceId, ref.work.id, ref.id]);
String associationWorkPairKey(WorkRef left, WorkRef right) {
  final keys = [associationWorkKey(left), associationWorkKey(right)]..sort();
  return jsonEncode(keys);
}

/// A detached publication receipt. Text, media order and source state stay in
/// the original SourceWork; association never rewrites them.
class AssociationPublication {
  AssociationPublication._(
    this.ref,
    this.creatorId,
    List<AssetRef> assets,
    Set<String> staticAssets,
    Map<String, String> versions,
    this.complete,
  ) : assets = List.unmodifiable(assets),
      staticAssets = Set.unmodifiable(staticAssets),
      versions = Map.unmodifiable(versions);

  factory AssociationPublication.fromWork(
    SourceWork work, {
    required String? creatorId,
    Map<String, String> versions = const {},
    int maxAssets = 512,
  }) {
    if (work.instanceId.isEmpty || work.data['id'] == null || work.id.isEmpty) {
      throw ArgumentError('A complete work identity is required');
    }
    if (maxAssets < 1) {
      throw ArgumentError('Positive asset limit required');
    }
    final rawAssets = work.data['assets'];
    if (rawAssets is! List || rawAssets.length > maxAssets) {
      return AssociationPublication._(work.ref, creatorId, [], {}, {}, false);
    }
    final assets = <AssetRef>[];
    final staticAssets = <String>{};
    final ids = <String>{};
    final staticWork =
        const {'image', 'illustration', 'manga'}.contains(work.type) &&
        jsonMap(work.data['animation']).isEmpty;
    var valid = rawAssets.length == work.assets.length;
    for (final asset in work.assets) {
      final id = asset['id'];
      if (id == null || '$id'.isEmpty || !ids.add('$id')) {
        valid = false;
        continue;
      }
      final ref = AssetRef(work.ref, '$id');
      assets.add(ref);
      if (staticWork &&
          SourceMediaItem.fromJson(asset).kind == SourceMediaKind.image) {
        staticAssets.add(associationAssetKey(ref));
      }
    }
    return AssociationPublication._(
      work.ref,
      creatorId?.trim().isNotEmpty == true ? creatorId : null,
      assets,
      staticAssets,
      {
        for (final asset in assets)
          if (versions[asset.id]?.isNotEmpty == true)
            asset.id: versions[asset.id]!,
      },
      valid &&
          assets.isNotEmpty &&
          work.mediaComplete &&
          jsonMap(work.data['animation']).isEmpty &&
          work.knownPageCount == assets.length &&
          staticAssets.length == assets.length &&
          const {'image', 'illustration', 'manga'}.contains(work.type),
    );
  }

  final WorkRef ref;
  final String? creatorId;
  final List<AssetRef> assets;
  final Set<String> staticAssets;

  /// Current, host-validated input/content versions, keyed by this work's asset.
  final Map<String, String> versions;
  final bool complete;
}

enum AssetAssociationEvidence {
  originalDigest,
  cachedInputDigest,
  sourceAssetLink,
  perceptualHash,
  spatialCheck,
}

/// Produced by host evidence verification, never deserialized from plugin JSON.
/// A source link or perceptual distance alone is insufficient to hide content.
class AssociationAssetLink {
  AssociationAssetLink(
    this.left,
    this.right, {
    required this.leftVersion,
    required this.rightVersion,
    required Set<AssetAssociationEvidence> evidence,
  }) : evidence = Set.unmodifiable(evidence) {
    if (leftVersion.isEmpty ||
        rightVersion.isEmpty ||
        left.variantId != null ||
        right.variantId != null) {
      throw ArgumentError('Exact versioned static assets are required');
    }
  }
  final AssetRef left, right;
  final String leftVersion, rightVersion;
  final Set<AssetAssociationEvidence> evidence;
  bool get sameImage =>
      evidence.contains(AssetAssociationEvidence.originalDigest) ||
      evidence.contains(AssetAssociationEvidence.sourceAssetLink) &&
          (evidence.contains(AssetAssociationEvidence.cachedInputDigest) ||
              evidence.contains(AssetAssociationEvidence.perceptualHash) &&
                  evidence.contains(AssetAssociationEvidence.spatialCheck));
}

class AssociationRelation {
  AssociationRelation._(
    this.left,
    this.right,
    Iterable<AssociationAssetLink> links, {
    required this.complete,
  }) : links = List.unmodifiable(links);
  final WorkRef left, right;
  final List<AssociationAssetLink> links;
  final bool complete;
}

class AssociationGroup {
  AssociationGroup._(Iterable<AssociationPublication> members)
    : members = List.unmodifiable(members);
  final List<AssociationPublication> members;
  WorkRef get anchor => members.first.ref;
}

class WorkAssociationPlan {
  WorkAssociationPlan._(
    Iterable<AssociationGroup> groups,
    Iterable<AssociationRelation> relations,
  ) : groups = List.unmodifiable(groups),
      relations = List.unmodifiable(relations);
  final List<AssociationGroup> groups;
  final List<AssociationRelation> relations;
}

/// Pure bounded policy, called off the rendering path. Every publication remains
/// a member exactly once. Complete groups require pairwise full correspondence;
/// connected components of partial or near-match edges are never merged.
WorkAssociationPlan planWorkAssociations(
  List<AssociationPublication> publications,
  List<AssociationAssetLink> links, {
  Set<String> separatePairs = const {},
  Set<String> unrelatedPairs = const {},
  int maxPublications = 256,
  int maxLinks = 4096,
}) {
  if (maxPublications < 1 || maxLinks < 1) {
    throw ArgumentError('Positive limits required');
  }
  final byWork = <String, AssociationPublication>{};
  for (final record in publications) {
    if (byWork.containsKey(associationWorkKey(record.ref))) {
      throw ArgumentError('Duplicate complete WorkRef');
    }
    byWork[associationWorkKey(record.ref)] = record;
  }
  if (publications.length > maxPublications || links.length > maxLinks) {
    return WorkAssociationPlan._(
      publications.map((p) => AssociationGroup._([p])),
      const [],
    );
  }
  final pairs = <String, List<AssociationAssetLink>>{};
  for (final link in links) {
    final left = byWork[associationWorkKey(link.left.work)];
    final right = byWork[associationWorkKey(link.right.work)];
    if (left == null ||
        right == null ||
        identical(left, right) ||
        left.creatorId == null ||
        left.creatorId != right.creatorId ||
        !left.staticAssets.contains(associationAssetKey(link.left)) ||
        !right.staticAssets.contains(associationAssetKey(link.right)) ||
        left.versions[link.left.id] != link.leftVersion ||
        right.versions[link.right.id] != link.rightVersion) {
      continue;
    }
    final pair = associationWorkPairKey(left.ref, right.ref);
    if (unrelatedPairs.contains(pair)) {
      continue;
    }
    if (link.sameImage ||
        link.evidence.contains(AssetAssociationEvidence.sourceAssetLink)) {
      (pairs[pair] ??= []).add(link);
    }
  }
  final full = <String>{};
  final relations = <AssociationRelation>[];
  for (final entry in pairs.entries) {
    final first = entry.value.first;
    final left = byWork[associationWorkKey(first.left.work)]!;
    final right = byWork[associationWorkKey(first.right.work)]!;
    final matches = <String, Set<String>>{};
    for (final link in entry.value.where((link) => link.sameImage)) {
      final a = associationAssetKey(link.left),
          b = associationAssetKey(link.right);
      (matches[a] ??= {}).add(b);
      (matches[b] ??= {}).add(a);
    }
    final complete =
        left.complete &&
        right.complete &&
        left.assets.length == right.assets.length &&
        [
          ...left.assets,
          ...right.assets,
        ].every((asset) => matches[associationAssetKey(asset)]?.length == 1);
    if (complete && !separatePairs.contains(entry.key)) {
      full.add(entry.key);
    }
    relations.add(
      AssociationRelation._(
        left.ref,
        right.ref,
        entry.value,
        complete: complete,
      ),
    );
  }
  final groups = <List<AssociationPublication>>[];
  for (final record in publications) {
    final group = groups
        .where(
          (group) => group.every(
            (member) =>
                full.contains(associationWorkPairKey(member.ref, record.ref)),
          ),
        )
        .firstOrNull;
    if (group == null) {
      groups.add([record]);
    } else {
      group.add(record);
    }
  }
  return WorkAssociationPlan._(groups.map(AssociationGroup._), relations);
}
