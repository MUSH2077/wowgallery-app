import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../support/isolated/plugins/work_associations.dart';

AssociationPublication publication(
  String instance,
  String id,
  List<String> assets, {
  String? creator = 'bound-creator',
  bool complete = true,
  int? pageCount,
  String mediaKind = 'image',
}) => AssociationPublication.fromWork(
  SourceWork.fromJson(instance, {
    'id': id,
    'mediaComplete': complete,
    if (pageCount != null) 'pageCount': pageCount,
    'assets': [
      for (final asset in assets) {'id': asset, 'mediaKind': mediaKind},
    ],
  }),
  creatorId: creator,
  versions: {for (final asset in assets) asset: '$asset-v1'},
);

AssociationAssetLink link(
  AssociationPublication left,
  String a,
  AssociationPublication right,
  String b, {
  Set<AssetAssociationEvidence> evidence = const {
    AssetAssociationEvidence.originalDigest,
  },
  String? leftVersion,
}) => AssociationAssetLink(
  left.assets.firstWhere((asset) => asset.id == a),
  right.assets.firstWhere((asset) => asset.id == b),
  leftVersion: leftVersion ?? left.versions[a]!,
  rightVersion: right.versions[b]!,
  evidence: evidence,
);

void main() {
  test(
    'full asset evidence folds records while preserving namespaces and page order',
    () {
      final a = publication('source.one', 'same-id', ['1', '2']);
      final b = publication('source.two', 'same-id', ['b2', 'b1']);
      final plan = planWorkAssociations(
        [a, b],
        [link(a, '1', b, 'b1'), link(a, '2', b, 'b2')],
      );
      expect(plan.groups, hasLength(1));
      expect(plan.groups.single.anchor.instanceId, 'source.one');
      expect(
        plan.groups.single.members.map((record) => record.ref.instanceId),
        ['source.one', 'source.two'],
      );
      expect(b.assets.map((asset) => asset.id), ['b2', 'b1']);
      expect(plan.relations.single.complete, true);
    },
  );

  test('partial overlap A(1,2), B(1), C(2) never hides either unique page', () {
    final a = publication('one', 'a', ['1', '2']);
    final b = publication('two', 'b', ['b1']);
    final c = publication('three', 'c', ['c2']);
    final plan = planWorkAssociations(
      [a, b, c],
      [link(a, '1', b, 'b1'), link(a, '2', c, 'c2')],
    );
    expect(plan.groups, hasLength(3));
    expect(plan.relations, hasLength(2));
    expect(plan.relations.every((relation) => !relation.complete), true);
    expect(plan.groups.expand((group) => group.members), [a, b, c]);
  });

  test(
    'near-match edges are not transitively merged into a three-record group',
    () {
      final a = publication('one', 'a', ['1']);
      final b = publication('two', 'b', ['2']);
      final c = publication('three', 'c', ['3']);
      const corroborated = {
        AssetAssociationEvidence.sourceAssetLink,
        AssetAssociationEvidence.perceptualHash,
        AssetAssociationEvidence.spatialCheck,
      };
      final plan = planWorkAssociations(
        [a, b, c],
        [
          link(a, '1', b, '2', evidence: corroborated),
          link(b, '2', c, '3', evidence: corroborated),
        ],
      );
      expect(plan.groups, hasLength(2));
      expect(plan.groups.every((group) => group.members.length < 3), true);
      expect(plan.groups.expand((group) => group.members), [a, b, c]);
    },
  );

  for (final evidence in <Set<AssetAssociationEvidence>>[
    {AssetAssociationEvidence.sourceAssetLink},
    {AssetAssociationEvidence.perceptualHash},
    {AssetAssociationEvidence.cachedInputDigest},
    {
      AssetAssociationEvidence.sourceAssetLink,
      AssetAssociationEvidence.perceptualHash,
    },
  ]) {
    test('insufficient evidence keeps records separate: $evidence', () {
      final a = publication('one', 'a', ['1']);
      final b = publication('two', 'b', ['2']);
      final plan = planWorkAssociations(
        [a, b],
        [link(a, '1', b, '2', evidence: evidence)],
      );
      expect(plan.groups, hasLength(2));
      expect(plan.relations.every((relation) => !relation.complete), true);
    });
  }

  test('an incomplete list cover cannot hide a multi-page record', () {
    final a = publication('one', 'a', ['1'], complete: false, pageCount: 3);
    final b = publication('two', 'b', ['2']);
    final plan = planWorkAssociations([a, b], [link(a, '1', b, '2')]);
    expect(plan.groups, hasLength(2));
    expect(plan.relations.single.complete, false);
  });

  test('version changes reject otherwise strong cached evidence', () {
    final a = publication('one', 'a', ['1']);
    final b = publication('two', 'b', ['2']);
    final plan = planWorkAssociations(
      [a, b],
      [link(a, '1', b, '2', leftVersion: 'old')],
    );
    expect(plan.groups, hasLength(2));
    expect(plan.relations, isEmpty);
  });

  for (final creator in [null, 'different-creator']) {
    test(
      'unbound or different authors stay outside the candidate scope: $creator',
      () {
        final a = publication('one', 'a', ['1']);
        final b = publication('two', 'b', ['2'], creator: creator);
        final plan = planWorkAssociations([a, b], [link(a, '1', b, '2')]);
        expect(plan.groups, hasLength(2));
        expect(plan.relations, isEmpty);
      },
    );
  }

  test(
    'separation and unrelated corrections can be reversed without deleting records',
    () {
      final a = publication('one', 'a', ['1']);
      final b = publication('two', 'b', ['2']);
      final pair = associationWorkPairKey(a.ref, b.ref);
      final evidence = [link(a, '1', b, '2')];
      final separate = planWorkAssociations(
        [a, b],
        evidence,
        separatePairs: {pair},
      );
      expect(separate.groups, hasLength(2));
      expect(separate.relations.single.complete, true);
      final unrelated = planWorkAssociations(
        [a, b],
        evidence,
        unrelatedPairs: {pair},
      );
      expect(unrelated.groups, hasLength(2));
      expect(unrelated.relations, isEmpty);
      expect(planWorkAssociations([a, b], evidence).groups, hasLength(1));
    },
  );

  test(
    'malformed, non-static, duplicate and over-budget assets never certify completeness',
    () {
      for (final assets in [
        [
          {'id': 'same'},
          {'id': 'same'},
        ],
        [
          {'id': '1'},
          'invalid',
        ],
        [
          {'id': '1', 'mediaKind': 'video'},
        ],
        [
          {'id': '1'},
          {'id': '2'},
          {'id': '3'},
        ],
      ]) {
        final work = SourceWork.fromJson('one', {'id': 'a', 'assets': assets});
        final record = AssociationPublication.fromWork(
          work,
          creatorId: 'creator',
          maxAssets: 2,
        );
        expect(record.complete, false);
        expect(work.data['assets'], assets);
      }
    },
  );

  test(
    'budget overflow preserves every publication and omits association work',
    () {
      final a = publication('one', 'a', ['1']);
      final b = publication('two', 'b', ['2']);
      final plan = planWorkAssociations(
        [a, b],
        [link(a, '1', b, '2')],
        maxPublications: 1,
      );
      expect(plan.groups.expand((group) => group.members), [a, b]);
      expect(plan.relations, isEmpty);
    },
  );

  test('projection is immutable and does not copy or rewrite source state', () {
    final data = {
      'id': 'a',
      'assets': [
        {'id': '1'},
      ],
      'description': 'source text',
      'isFavorite': true,
      'interactionKnown': false,
    };
    final before = jsonEncode(data);
    final a = AssociationPublication.fromWork(
      SourceWork.fromJson('one', data),
      creatorId: 'creator',
    );
    final plan = planWorkAssociations([a], const []);
    expect(jsonEncode(data), before);
    expect(() => a.assets.clear(), throwsUnsupportedError);
    expect(() => a.versions['1'] = 'changed', throwsUnsupportedError);
    expect(() => plan.groups.single.members.clear(), throwsUnsupportedError);
  });
}
