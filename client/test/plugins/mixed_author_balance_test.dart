import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/mixed_creator_controller.dart';

CreatorFeedBinding author(
  String id, {
  String? site,
  String? account,
  int epoch = 0,
}) => CreatorFeedBinding(
  id,
  CreatorAccount.fromJson({
    'id': account ?? id,
    'instanceId': site ?? id,
    'creatorId': account ?? id,
  }),
  [
    CreatorWorkStream.fromJson({'id': 'works', 'operation': 'creatorWorks'}),
  ],
  epoch: epoch,
);
Map<String, dynamic> works(List<String> ids, {Object? cursor}) => {
  'items': [
    for (final id in ids)
      {
        'id': id,
        'postedAt':
            '2026-10-${id.replaceAll(RegExp(r'\D'), '').padLeft(2, '0')}',
        'assets': [
          {'id': '0', 'mimeType': 'image/jpeg'},
          {'id': '1', 'mimeType': 'image/jpeg'},
        ],
      },
  ],
  'cursor': cursor,
};
List<String> ids(MixedCreatorController c) => c.works.map((w) => w.id).toList();

void main() {
  test(
    'refresh retains failed authors and targeted recovery makes no extra author reads',
    () async {
      var phase = 0;
      final calls = <String>[];
      final c = MixedCreatorController((site, op, p, cancel) async {
        calls.add(site);
        if (phase == 1 && site == 'B') {
          throw const FormatException('unavailable');
        }
        return works(['$site${phase == 0 ? 1 : 2}'], cursor: 'next');
      }, isVisible: (_) => true)..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([author('A'), author('B')]);
      await c.loadRound();
      c.beginReading();
      phase = 1;
      c.reset(latest: true);
      await c.loadRound();
      expect(ids(c), ['A2', 'B1']);
      expect(c.streams.last.error, isNotNull);
      phase = 2;
      await c.retryStream(c.streams.last);
      expect(ids(c), ['A2', 'B2']);
      expect(calls.where((s) => s == 'A'), hasLength(2));
      expect(calls.where((s) => s == 'B'), hasLength(3));
    },
  );

  test(
    'uneven authors rotate newest first without dropping remaining multi-image works',
    () async {
      var requests = 0;
      final c = MixedCreatorController((site, op, p, cancel) async {
        requests++;
        return works([
          for (var i = 1; i <= {'A': 10, 'B': 3, 'C': 2}[site]!; i++) '$site$i',
        ]);
      }, isVisible: (_) => true)..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([author('A'), author('B'), author('C')]);
      await c.loadRound();
      c.applyPending();
      expect(ids(c), [
        'A10',
        'B3',
        'C2',
        'A9',
        'B2',
        'C1',
        'A8',
        'B1',
        'A7',
        'A6',
        'A5',
        'A4',
        'A3',
        'A2',
        'A1',
      ]);
      expect(c.works.every((w) => w.assets.length == 2), true);
      expect(requests, 3);
    },
  );

  test(
    'multiple accounts share one local-author bucket and shared works appear once',
    () async {
      final c = MixedCreatorController(
        (site, op, p, cancel) async => works(
          site == 'one'
              ? ['a3', 'a1']
              : site == 'two'
              ? ['a2']
              : ['b2', 'b1'],
        ),
        isVisible: (_) => true,
      )..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([
        author('A', site: 'one', account: 'one'),
        author('A', site: 'two', account: 'two'),
        author('B', site: 'three'),
        author('C', site: 'one', account: 'shared'),
      ]);
      await c.loadRound();
      c.applyPending();
      expect(ids(c), ['a3', 'b2', 'a2', 'b1', 'a1']);
      expect(c.works.map((w) => w.ref).toSet(), hasLength(5));
    },
  );

  test(
    'filters run before balancing and unknown dates keep stable arrival order',
    () async {
      var visible = false;
      final c = MixedCreatorController(
        (site, op, p, cancel) async => {
          'items': [
            ...works(['${site}2'])['items'],
            for (final id in ['unknown-first', 'unknown-second'])
              {
                'id': site + id,
                'assets': [
                  {'id': '0'},
                ],
              },
          ],
        },
        isVisible: (w) => w.instanceId != 'A' || visible,
      )..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([author('A'), author('B')]);
      await c.loadRound();
      c.applyPending();
      expect(ids(c), ['B2', 'Bunknown-first', 'Bunknown-second']);
      visible = true;
      c.applyPending();
      expect(ids(c), [
        'A2',
        'B2',
        'Aunknown-first',
        'Bunknown-first',
        'Aunknown-second',
        'Bunknown-second',
      ]);
    },
  );

  test(
    'viewer pagination preserves its prefix and continues after the last author',
    () async {
      final c = MixedCreatorController(
        (site, op, p, cancel) async => p.containsKey('cursor')
            ? works(['${site}3'])
            : works(site == 'A' ? ['A1', 'A2'] : ['B1'], cursor: 'next'),
        isVisible: (_) => true,
      )..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([author('A'), author('B')]);
      await c.loadRound();
      c.applyPending();
      final prefix = ids(c);
      expect(prefix, ['A2', 'B1', 'A1']);
      final sequence = GalleryWorkSequence.mixed(
        c.works.map((w) => w.ref),
        loadMore: c.loadSequence,
        isAllowed: c.contains,
        continuation: () => c.continuation,
      );
      c.beginReading();
      final next = await sequence.move(c.works.last.ref, 1);
      expect(next!.id, 'B3');
      expect(ids(c), [...prefix, 'B3', 'A3']);
      expect(sequence.refs.map((r) => r.id), ids(c));
      expect((await sequence.move(next, -1))!.id, 'A1');
      expect((await sequence.move(next, 1))!.id, 'A3');
      c.applyPending();
      expect(ids(c), ['A3', 'B3', 'A2', 'B1', 'A1']);
      expect(sequence.refs.map((r) => r.id), [...prefix, 'B3', 'A3']);
    },
  );

  test(
    'slow first pages never block ready cards or reorder a reading prefix',
    () async {
      final slow = Completer<Map<String, dynamic>>();
      var requests = 0;
      final c = MixedCreatorController((site, op, p, cancel) async {
        requests++;
        return site == 'B' ? slow.future : works(['A1']);
      }, isVisible: (_) => true)..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([author('A'), author('B')]);
      final round = c.loadRound();
      await Future<void>.delayed(Duration.zero);
      expect(ids(c), ['A1']);
      c.beginReading();
      slow.complete(works(['B2', 'B1']));
      await round;
      expect(ids(c), ['A1']);
      await c.loadSequence();
      expect(ids(c), ['A1', 'B2', 'B1']);
      expect(requests, 2);
    },
  );

  test(
    'account replacement rejects late old results in balanced mode',
    () async {
      final old = Completer<Map<String, dynamic>>();
      var first = true;
      final c = MixedCreatorController((site, op, p, cancel) async {
        if (first) {
          first = false;
          return old.future;
        }
        return works(['fresh1']);
      }, isVisible: (_) => true)..sort = 'balanced';
      addTearDown(c.dispose);
      c.select([author('A')]);
      final round = c.loadRound();
      c.select([author('A', epoch: 1)]);
      old.complete(works(['stale1']));
      await round;
      expect(ids(c), isEmpty);
      await c.loadRound();
      expect(ids(c), ['fresh1']);
    },
  );
}
