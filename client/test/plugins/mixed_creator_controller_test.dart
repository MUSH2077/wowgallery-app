import 'dart:async';
import 'package:wowgallery/library/mixed_feed_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/creator_library.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/mixed_creator_controller.dart';
import 'package:wowgallery/plugins/gallery_continuation.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';

CreatorFeedBinding binding(int id, {String? instance}) => CreatorFeedBinding(
  'author$id',
  CreatorAccount.fromJson({
    'id': 'account$id',
    'instanceId': instance ?? 'site$id',
    'creatorId': '$id',
  }),
  [
    CreatorWorkStream.fromJson({
      'id': 'works',
      'operation': 'creatorWorks',
      'timestampKind': 'published',
    }),
  ],
);
Map<String, dynamic> page(String id, {Object? cursor, String? date}) => {
  'items': [
    {
      'id': id,
      'postedAt': date,
      'assets': [
        {'id': '0', 'mimeType': 'image/jpeg'},
      ],
    },
  ],
  'cursor': cursor,
};

void main() {
  test(
    'restore batches only one session and discards deselected rows',
    () async {
      final gate = Completer<void>();
      final sizes = <int>[];
      final feed = MixedCreatorController(
        (_, _, _, _) async => page('live'),
        automaticPublication: true,
        isVisible: (_) => true,
        readCache: (batch, current) async {
          sizes.add(batch.length);
          expect(
            batch.map((s) => s.binding.account.instanceId).toSet(),
            hasLength(1),
          );
          expect(batch.map((s) => s.binding.context).toSet(), hasLength(1));
          await gate.future;
          return {
            for (final s in batch)
              s: MixedFeedSnapshot([
                {
                  'id': s.binding.creatorId,
                  'assets': [
                    {'id': '0', 'mimeType': 'image/jpeg'},
                  ],
                },
              ], null),
          };
        },
      );
      addTearDown(feed.dispose);
      final authors = [
        for (var i = 0; i < 34; i++) binding(i, instance: 'same'),
        binding(34),
      ];
      feed.select(authors);
      final restoring = feed.restoreCache()!;
      expect(feed.restoreCache(), isNull);
      feed.select(authors.skip(1).toList());
      gate.complete();
      await restoring;
      expect(sizes..sort(), [1, 2, 16, 16]);
      expect(feed.works, hasLength(34));
      expect(feed.works.map((work) => work.id), isNot(contains('author0')));
      expect(feed.streams.every((stream) => !stream.restoring), isTrue);
    },
  );

  test(
    'latest merge repositions corrected dates and retains undated order',
    () async {
      var refresh = false;
      final feed = MixedCreatorController(
        (_, _, _, _) async => {
          'items': refresh
              ? [
                  ...page('c', date: '2026-12-10')['items'],
                  ...page('a')['items'],
                  ...page('u', date: '2026-12-11')['items'],
                  ...page('x')['items'],
                ]
              : [
                  ...page('a', date: '2026-12-12')['items'],
                  ...page('b', date: '2026-12-10')['items'],
                  ...page('u')['items'],
                  ...page('v')['items'],
                ],
        },
        automaticPublication: true,
        isVisible: (_) => true,
      );
      addTearDown(feed.dispose);
      feed.select([binding(1)]);
      await feed.loadRound();
      feed.applyPending();
      expect(feed.works.map((w) => w.id), ['a', 'b', 'u', 'v']);
      refresh = true;
      feed.reset(latest: true);
      await feed.loadRound();
      feed.finishRefresh();
      expect(feed.works.map((w) => w.id), ['u', 'b', 'c', 'a', 'v', 'x']);
      feed.applyPending(order: 'oldest');
      expect(feed.works.map((w) => w.id), ['b', 'c', 'u', 'a', 'v', 'x']);
      feed.applyPending(order: 'newest');
      expect(feed.works.map((w) => w.id), ['u', 'b', 'c', 'a', 'v', 'x']);
    },
  );

  test(
    'equal selections keep the stream, changed parameters invalidate it',
    () async {
      final feed = MixedCreatorController(
        (site, op, p, cancel) async => page('visible'),
        isVisible: (_) => true,
        visibilityRevision: () => 0,
      );
      addTearDown(feed.dispose);
      final original = binding(1);
      CreatorFeedBinding selected(int value, {bool cacheOnly = false}) =>
          CreatorFeedBinding(
            original.creatorId,
            original.account,
            [
              CreatorWorkStream.fromJson({
                'id': 'works',
                'parameters': {
                  'filter': [value],
                },
              }),
            ],
            context: 'session',
            cacheOnly: cacheOnly,
          );

      feed.select([selected(1)]);
      await feed.loadRound();
      final stream = feed.streams.single;
      final works = feed.displayedWorks;
      expect(works.single.id, 'visible');
      var notifications = 0;
      feed.addListener(() => notifications++);
      feed.select([selected(1)]);
      expect(notifications, 0);
      expect(feed.displayedWorks, same(works));
      feed.select([selected(1, cacheOnly: true)]);
      expect(feed.streams.single, same(stream));
      expect(feed.streams.single.binding.cacheOnly, isTrue);
      feed.select([selected(2)]);
      expect(feed.streams.single, isNot(same(stream)));
      expect(feed.displayedWorks, isEmpty);
      expect(feed.removalVersion, 1);
    },
  );

  test(
    'progress reuses published work and revocation refreshes coverage',
    () async {
      final later = Completer<Map<String, dynamic>>();
      var visible = true, revision = 0, evaluations = 0;
      final feed = MixedCreatorController(
        (site, op, p, cancel) async =>
            site == 'slow' ? later.future : page('first', date: '2026-12-10'),
        isVisible: (_) {
          evaluations++;
          return visible;
        },
        visibilityRevision: () => revision,
        automaticPublication: true,
      );
      addTearDown(feed.dispose);
      final first = binding(1), slow = binding(2, instance: 'slow');
      final authors = [
        for (final b in [first, slow])
          LibraryCreator.fromJson({
            'id': b.creatorId,
            'name': 'name',
            'accounts': [b.account.toJson()],
          }),
      ];
      MixedFeedCoverage coverage() =>
          feed.coverage(authors, included: (_, _) => true);
      feed.select([first, slow]);
      feed.reset(latest: true);
      final head = feed.waitForRefreshHead();
      final reading = feed.loadRound(firstPagesOnly: true);
      await head;
      final works = feed.displayedWorks;
      expect(works.single.id, 'first');
      expect(feed.pendingUpdates, 0);
      later.complete(page('second', date: '2026-12-11'));
      await reading;
      expect(feed.displayedWorks, same(works));
      expect(feed.pendingUpdates, 1);
      expect(coverage().count(MixedAccountState.displayed), 1);
      expect(coverage().count(MixedAccountState.pending), 1);
      final before = evaluations;
      expect(feed.displayedWorks, same(works));
      expect(feed.pendingUpdates, 1);
      expect(coverage().count(MixedAccountState.displayed), 1);
      expect(evaluations, before);
      visible = false;
      revision++;
      expect(feed.displayedWorks, isEmpty);
      expect(feed.pendingUpdates, 0);
      expect(coverage().count(MixedAccountState.displayed), 0);
      visible = true;
      revision++;
      feed.showLatest();
      expect(feed.displayedWorks.map((work) => work.id), ['second', 'first']);
      feed.select([slow]);
      expect(feed.displayedWorks.single.id, 'second');
      expect(feed.removalVersion, 1);
    },
  );

  test(
    'pull commits a useful result before slow authors and leaves the late head pending',
    () async {
      final slow = Completer<Map<String, dynamic>>();
      final feed = MixedCreatorController(
        (site, op, p, cancel) async =>
            site == 'slow' ? slow.future : page('ready', date: '2026-12-10'),
        isVisible: (_) => true,
        automaticPublication: true,
      );
      addTearDown(feed.dispose);
      feed.select([binding(0, instance: 'slow'), binding(1, instance: 'fast')]);
      feed.reset(latest: true);
      final refresh = feed.waitForRefreshHead();
      final reading = feed.loadRound(firstPagesOnly: true);
      await refresh.timeout(const Duration(seconds: 2));
      expect(feed.works.single.id, 'ready');
      expect(feed.busy, true);
      slow.complete(page('late', date: '2026-12-11'));
      await reading;
      expect(feed.works.single.id, 'ready');
      expect(feed.pendingUpdates, 1);
      expect(feed.refreshVersion, 1);
    },
  );

  test(
    'a failed cache thumbnail schedules only its own live page, once',
    () async {
      final calls = <String>[];
      final feed = MixedCreatorController(
        (site, op, p, c) async {
          calls.add(site);
          final live = page(site);
          live['items'][0]['assets'] = [
            {
              'id': '0',
              'mimeType': 'image/jpeg',
              'thumbnailResource': {
                'kind': 'http',
                'locator': 'https://example.test/live',
              },
            },
          ];
          return live;
        },
        readCache: (batch, current) async => {
          for (final s in batch)
            s: MixedFeedSnapshot([
              Map<String, dynamic>.from(
                (page(s.binding.account.instanceId)['items'] as List).single
                    as Map,
              ),
            ], DateTime.utc(2026)),
        },
        isVisible: (_) => true,
        automaticPublication: true,
      );
      addTearDown(feed.dispose);
      feed.select([binding(1), binding(2)]);
      await feed.restoreCache();
      expect(feed.hasUnvisited, false);
      const ref = WorkRef('site1', 'site1');
      expect(feed.thumbnailRecoveryPending(ref), true);
      expect(feed.recoverThumbnail(ref), true);
      expect(feed.thumbnailRecoveryPending(ref), true);
      expect(feed.recoverThumbnail(ref), false);
      await feed.coverFirstPages(shouldContinue: () => true);
      expect(calls, ['site1']);
      expect(feed.recoverThumbnail(ref), false);
      expect(feed.thumbnailRecoveryPending(ref), false);
      expect(
        feed.publishedAsset(
          const AssetRef(ref, '0', quality: 'thumbnail'),
        )?['thumbnailResource']?['locator'],
        'https://example.test/live',
      );
      expect(
        feed.publishedAsset(const AssetRef(ref, 'other', quality: 'thumbnail')),
        isNull,
      );
    },
  );

  test(
    'large groups share slots across sites and serialize same-account entries',
    () async {
      final waiting = Completer<void>();
      final started = <String>[];
      final feed = MixedCreatorController(
        (site, op, p, c) async {
          started.add('$site/${p['id']}');
          await waiting.future;
          return page('$site/${p['id']}');
        },
        isVisible: (_) => true,
        automaticPublication: true,
      );
      addTearDown(feed.dispose);
      final authors = List.generate(23, (i) => binding(i, instance: 'first'));
      final a = authors.first;
      authors[0] = CreatorFeedBinding(a.creatorId, a.account, [
        ...a.streams,
        CreatorWorkStream.fromJson({
          'id': 'second',
          'operation': 'creatorWorks',
        }),
      ]);
      feed.select([...authors, binding(25, instance: 'second')]);
      final round = feed.loadRound(firstPagesOnly: true);
      expect(started.length, 3);
      expect(started.toSet().length, 3);
      expect(started, contains('second/25'));
      waiting.complete();
      await round;
      expect(feed.lastRoundAccounts, 20);
    },
  );
  test(
    'a slow author leaves room for another author of the same source',
    () async {
      final slow = Completer<Map<String, dynamic>>();
      final started = <String>[];
      final feed = MixedCreatorController(
        (site, op, p, cancel) async {
          started.add('${p['id']}');
          if (p['id'] == '0') return slow.future;
          return page('w${p['id']}');
        },
        isVisible: (_) => true,
        automaticPublication: true,
      );
      addTearDown(feed.dispose);
      feed.select(List.generate(4, (i) => binding(i, instance: 'site')));
      final reading = feed.loadRound(firstPagesOnly: true);
      await Future<void>.delayed(Duration.zero);
      expect(started, ['0', '1', '2', '3']);
      expect(feed.works.first.id, 'w1');
      slow.complete(page('slow'));
      await reading;
    },
  );

  test(
    'coverage uses distinct authors and keeps provisional accounts in the denominator',
    () async {
      final feed = MixedCreatorController(
        (site, op, p, cancel) async => page('w'),
        isVisible: (_) => true,
        automaticPublication: true,
      );
      addTearDown(feed.dispose);
      final a = binding(1), b = binding(2);
      final authors = [
        for (final v in [a, b])
          LibraryCreator.fromJson({
            'id': v.creatorId,
            'name': 'name',
            'accounts': [v.account.toJson()],
          }),
      ];
      feed.select([a]);
      await feed.loadRound();
      final coverage = feed.coverage(authors, included: (_, _) => true);
      expect(coverage.checkedAuthors, 1);
      expect(coverage.participatingAuthors, 2);
    },
  );
  test(
    'first screen is sorted once, refresh commits once, and failure preserves the snapshot',
    () async {
      final late = Completer<Map<String, dynamic>>();
      var round = 0;
      final feed = MixedCreatorController(
        (site, op, p, cancel) async {
          if (round == 2) {
            throw const PluginExecutionException('offline', code: 'network');
          }
          if (round == 0 && site == 'site2') return late.future;
          return page(
            '$site-$round',
            date: round == 1 ? '2026-12-05' : '2026-12-01',
          );
        },
        isVisible: (_) => true,
        automaticPublication: true,
      )..firstScreenSize = 2;
      addTearDown(feed.dispose);
      feed.select([binding(1), binding(2)]);
      final initial = feed.loadRound();
      await Future<void>.delayed(Duration.zero);
      expect(feed.works, isEmpty);
      late.complete(page('b', date: '2026-12-03'));
      await initial;
      expect(feed.works.map((w) => w.id), ['b', 'site1-0']);
      round++;
      feed.reset(latest: true);
      await feed.loadRound();
      expect(feed.works.map((w) => w.id), ['b', 'site1-0']);
      feed.finishRefresh();
      expect(feed.works.map((w) => w.id), [
        'site1-1',
        'site2-1',
        'b',
        'site1-0',
      ]);
      expect(feed.refreshVersion, 1);
      round++;
      feed.reset(latest: true);
      await feed.loadRound();
      feed.finishRefresh();
      expect(feed.works, hasLength(4));
      expect(feed.refreshVersion, 1);
    },
  );
  test(
    'timeline stages late works until explicit merge and viewer only appends older pages',
    () async {
      final late = Completer<Map<String, dynamic>>();
      var slowCalls = 0;
      final controller = MixedCreatorController(
        (site, op, p, cancel) async {
          if (site == 'site2' && slowCalls++ == 0) return late.future;
          if (site == 'site2') return page('late', date: '2026-12-03');
          if (p['cursor'] != null) return page('older', date: '2026-12-01');
          return page('first', date: '2026-12-02', cursor: 'next');
        },
        isVisible: (_) => true,
        automaticPublication: true,
      );
      addTearDown(controller.dispose);
      controller.select([binding(1), binding(2)]);
      final initial = controller.loadRound();
      await Future<void>.delayed(Duration.zero);
      expect(controller.works.map((work) => work.id), ['first']);
      controller.beginReading();
      late.complete(page('late', date: '2026-12-03'));
      await initial;
      expect(controller.works.map((work) => work.id), ['first']);
      expect(controller.pendingCount, 1);
      expect((await controller.loadSequence()).map((w) => w.id), [
        'first',
        'older',
      ]);
      expect(controller.pendingCount, 1);
      expect(controller.continuation.state, GalleryContinuationState.ended);
      controller.applyPending();
      expect(controller.works.map((work) => work.id), [
        'late',
        'first',
        'older',
      ]);
      controller.reset();
      await controller.coverFirstPages(shouldContinue: () => true);
      expect(controller.works.map((work) => work.id), [
        'late',
        'first',
        'older',
      ]);
      expect(controller.hasPending, isFalse);
    },
  );

  test(
    'automatic first coverage starts no queued requests while hidden and resumes',
    () async {
      final first = Completer<Map<String, dynamic>>();
      final visited = <String>[];
      final controller = MixedCreatorController((site, op, p, cancel) {
        visited.add(site);
        return visited.length <= 3 ? first.future : Future.value(page(site));
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select(List.generate(25, binding));
      final coverage = controller.coverFirstPages(shouldContinue: () => true);
      await Future<void>.delayed(Duration.zero);
      expect(visited, hasLength(3));
      controller.setVisible(false);
      first.complete(page('first'));
      await Future<void>.delayed(Duration.zero);
      expect(visited, hasLength(3));
      controller.setVisible(true);
      await coverage;
      expect(visited, hasLength(25));
      expect(controller.hasUnvisited, false);
    },
  );
  test(
    'resuming coverage after pause does not join an obsolete generation',
    () async {
      final oldRead = Completer<Map<String, dynamic>>();
      final visited = <String>[];
      final controller = MixedCreatorController((site, op, p, cancel) {
        visited.add(site);
        return site == 'site0' ? oldRead.future : Future.value(page(site));
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(0)]);
      final previous = controller.coverFirstPages(shouldContinue: () => true);
      await Future<void>.delayed(Duration.zero);
      controller.pause();
      controller.select([binding(1)]);
      await controller.coverFirstPages(shouldContinue: () => true);
      expect(visited, ['site0', 'site1']);
      expect(controller.works.single.ref.id, 'site1');
      oldRead.complete(page('obsolete'));
      await previous;
      expect(controller.works.single.ref.id, 'site1');
    },
  );
  test(
    'first-page coverage visits 100 accounts without history and shares an existing round',
    () async {
      final calls = <Map<String, dynamic>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls.add(p);
        return page('${p['id']}', cursor: 'next');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select(
        List.generate(100, (i) => binding(i, instance: 'same')),
      );
      final first = controller.loadRound();
      await controller.coverFirstPages(shouldContinue: () => true);
      await first;
      expect(calls, hasLength(100));
      expect(calls.every((p) => !p.containsKey('cursor')), true);
      expect(controller.lastRoundAccounts, lessThanOrEqualTo(20));
      await controller.coverFirstPages(shouldContinue: () => true);
      expect(calls, hasLength(100));
    },
  );

  test(
    'coverage separates excluded, unbound, opted-out and displayed accounts',
    () async {
      final controller = MixedCreatorController(
        (site, op, p, cancel) async => page('one'),
        isVisible: (_) => true,
      );
      addTearDown(controller.dispose);
      final ready = binding(1);
      final off = binding(2);
      controller.select([
        ready,
        CreatorFeedBinding(
          ready.creatorId,
          off.account,
          [],
          notice: 'disabled',
          reason: MixedAccountState.optedOut,
        ),
      ]);
      await controller.loadRound();
      final creator = LibraryCreator.fromJson({
        'id': 'author1',
        'name': 'Artist',
        'accounts': [
          ready.account.toJson(),
          off.account.toJson(),
          {'id': 'public', 'url': 'https://example.test/artist'},
          {'id': 'excluded', 'instanceId': 'site3', 'creatorId': '3'},
        ],
      });
      final snapshot = controller.coverage([
        creator,
      ], included: (_, a) => a.id != 'excluded');
      expect(snapshot.accounts.map((a) => a.state), [
        MixedAccountState.displayed,
        MixedAccountState.optedOut,
        MixedAccountState.unbound,
        MixedAccountState.excluded,
      ]);
      expect(snapshot.participatingAccounts, 1);
      expect(snapshot.participatingAuthors, 1);
      expect(snapshot.checkedAuthors, 1);
      expect(snapshot.loadedEntries, 1);
      controller.beginReading();
      final next = binding(3);
      controller.select([
        ...controller.bindings,
        CreatorFeedBinding(ready.creatorId, next.account, next.streams),
      ]);
      await controller.loadRound();
      final withNew = creator.copy({
        'accounts': [
          ...creator.accounts.map((a) => a.toJson()),
          next.account.toJson(),
        ],
      });
      expect(controller.works, hasLength(1));
      expect(controller.pendingCount, 1);
      expect(
        controller
            .coverage([withNew], included: (_, a) => a.id != 'excluded')
            .accounts
            .last
            .state,
        MixedAccountState.pending,
      );
    },
  );

  test(
    'preview origin comes from owning streams and rejects ambiguous contexts',
    () async {
      final controller = MixedCreatorController(
        (site, op, p, cancel) async => page('same'),
        isVisible: (_) => true,
      );
      addTearDown(controller.dispose);
      CreatorFeedBinding contextual(int n, String context) {
        final b = binding(n, instance: 'site1');
        return CreatorFeedBinding(
          b.creatorId,
          b.account,
          b.streams,
          context: context,
        );
      }

      controller.select([contextual(1, 'original')]);
      await controller.loadRound();
      expect(
        controller.previewContextOf(const WorkRef('site1', 'same')),
        'original',
      );
      controller.select([contextual(1, 'original'), contextual(2, 'other')]);
      await controller.loadRound();
      expect(
        controller.previewContextOf(const WorkRef('site1', 'same')),
        isNull,
      );
      expect(
        controller.previewContextOf(const WorkRef('site1', 'missing')),
        isNull,
      );
      controller.select([contextual(2, 'other')]);
      expect(controller.works.single.id, 'same');
      expect(
        controller.previewContextOf(const WorkRef('site1', 'same')),
        isNull,
      );
      controller.select([contextual(1, 'replacement')]);
      expect(controller.works, isEmpty);
      expect(
        controller.previewContextOf(const WorkRef('site1', 'same')),
        isNull,
      );
      await controller.loadRound();
      expect(
        controller.previewContextOf(const WorkRef('site1', 'same')),
        'replacement',
      );
    },
  );

  test(
    'disabling one entry retains the other cursor and cancels only its request',
    () async {
      final pending = Completer<Map<String, dynamic>>();
      PluginCancellation? token;
      final calls = <Map<String, dynamic>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls.add(p);
        if (p['type'] == 'manga') {
          token = cancel;
          return pending.future;
        }
        return page('illust', cursor: 'illust-next');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final b = binding(1);
      final entries = [
        for (final type in ['illust', 'manga'])
          CreatorWorkStream.fromJson({
            'id': type,
            'parameters': {'type': type},
          }),
      ];
      controller.select([CreatorFeedBinding(b.creatorId, b.account, entries)]);
      final first = controller.loadRound();
      await Future<void>.delayed(Duration.zero);
      final retained = controller.streams.first;
      controller.select([
        CreatorFeedBinding(b.creatorId, b.account, [entries.first]),
      ]);
      expect(token!.isCancelled, true);
      expect(identical(controller.streams.single, retained), true);
      expect(controller.streams.single.cursor, 'illust-next');
      expect(controller.works.single.id, 'illust');
      pending.complete(page('removed'));
      await first;
      await controller.loadRound();
      expect(calls.last['cursor'], 'illust-next');
      expect(controller.works.map((w) => w.id), ['illust']);
    },
  );
  test(
    'explicit refresh publishes the first success even after reading and keeps failures',
    () async {
      var phase = 0;
      final fresh = Completer<Map<String, dynamic>>();
      final controller = MixedCreatorController((site, op, p, cancel) async {
        if (phase == 0) return page('old', cursor: 'old-next');
        if (site == 'site2') throw const FormatException('refresh failed');
        return fresh.future;
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1), binding(2)]);
      await controller.loadRound();
      phase = 1;
      controller.reset(latest: true);
      final round = controller.loadRound();
      controller.beginReading();
      expect(controller.works, hasLength(2));
      fresh.complete(page('fresh', cursor: 'new-next'));
      await round;
      expect(controller.refreshVersion, 1);
      expect(controller.works.map((w) => '${w.instanceId}/${w.id}'), [
        'site2/old',
        'site1/fresh',
      ]);
      expect(controller.streams.last.cursor, 'old-next');
      expect(controller.streams.last.refreshPending, true);
      controller.reset(latest: true);
      phase = 2;
      controller.select([binding(2)]);
      await controller.loadRound();
      expect(controller.refreshVersion, 1);
      expect(controller.works.single.id, 'old');
    },
  );
  test(
    'paused sequence is normal and a targeted hidden resume keeps its cursor',
    () async {
      var calls = 0;
      final cursors = <Object?>[];
      var visible = true;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        cursors.add(p['cursor']);
        calls++;
        return page('$calls', cursor: '$calls');
      }, isVisible: (_) => visible);
      addTearDown(controller.dispose);
      controller.select([binding(1)]);
      await controller.loadRound();
      final sequence = GalleryWorkSequence.mixed(
        controller.works.map((w) => w.ref),
        loadMore: controller.loadSequence,
        continuation: () => controller.continuation,
        resume: controller.resumeSequence,
      );
      visible = false;
      controller.setVisible(false);
      expect(await sequence.move(const WorkRef('site1', '1'), 1), isNull);
      expect(calls, 4);
      expect(sequence.status.state, GalleryContinuationState.paused);
      expect(sequence.exhausted, false);
      visible = true;
      await sequence.retryContinuation();
      expect(cursors.last, '4');
      expect((await sequence.move(const WorkRef('site1', '1'), 1))!.id, '2');
    },
  );
  test(
    'an unchanged opaque cursor fails without dropping the current work',
    () async {
      var calls = 0;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls++;
        return page(
          '$calls',
          cursor: calls == 1 ? {'a': 1, 'b': 2} : {'b': 2, 'a': 1},
        );
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1)]);
      await controller.loadRound();
      await controller.loadRound();
      expect(controller.works.single.id, '1');
      expect(controller.continuation.state, GalleryContinuationState.failed);
      expect(controller.streams.single.cursor, {'a': 1, 'b': 2});
      expect((await controller.loadSequence()).map((r) => r.toJson()), [
        const WorkRef('site1', '1').toJson(),
      ]);
      expect(calls, 2);
    },
  );
  test(
    'one batch completes every enabled entry first page without reading history',
    () async {
      final calls = <Map<String, dynamic>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls.add(p);
        return page(
          '${p['type']}',
          cursor: 'next',
          date: p['type'] == 'manga' ? '2026-10-13' : '2026-10-01',
        );
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final account = binding(1);
      controller.select([
        CreatorFeedBinding(account.creatorId, account.account, [
          for (final type in ['illust', 'manga'])
            CreatorWorkStream.fromJson({
              'id': type,
              'operation': 'creatorWorks',
              'timestampKind': 'published',
              'parameters': {'type': type},
            }),
        ]),
      ]);
      await controller.loadRound(firstPagesOnly: true);
      expect(calls.map((p) => p['type']), ['illust', 'manga']);
      expect(calls.every((p) => !p.containsKey('cursor')), true);
      expect(controller.works.map((w) => w.id), ['manga', 'illust']);
      expect(controller.lastRoundAccounts, 1);
    },
  );
  test(
    'a buffered refresh cannot skip its next page before the explicit merge',
    () async {
      var phase = 0;
      final cursors = <Object?>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        cursors.add(p['cursor']);
        return page(
          phase == 0
              ? 'old'
              : p['cursor'] == null
              ? 'fresh'
              : 'second',
          cursor: p['cursor'] == null ? 'next' : null,
        );
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1)]);
      await controller.loadRound();
      controller.reset();
      controller.beginReading();
      phase = 1;
      await controller.loadRound();
      await controller.loadRound();
      expect(cursors, [null, null]);
      expect(controller.works.single.id, 'old');
      controller.applyPending();
      await controller.loadRound();
      controller.applyPending();
      expect(controller.works.map((w) => w.id), ['fresh', 'second']);
      expect(cursors.last, 'next');
    },
  );
  test(
    'reading during refresh keeps old results until an explicit merge',
    () async {
      final fresh = Completer<Map<String, dynamic>>();
      var refresh = false;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        return refresh ? fresh.future : page('old', date: '2026-10-01');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1)]);
      await controller.loadRound();
      controller.reset();
      refresh = true;
      final round = controller.loadRound();
      controller.beginReading();
      fresh.complete(page('new', date: '2026-10-12'));
      await round;
      expect(controller.works.map((w) => w.id), ['old']);
      expect(controller.pendingCount, 1);
      controller.applyPending();
      expect(controller.works.map((w) => w.id), ['new']);
    },
  );
  test(
    'waiting concurrent retries recheck the twenty-account budget',
    () async {
      final blocked = <Completer<Map<String, dynamic>>>[];
      var delay = false;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        if (!delay) throw const FormatException('initial failure');
        final done = Completer<Map<String, dynamic>>();
        blocked.add(done);
        return done.future;
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final failures = List.generate(21, (i) => binding(i, instance: 'retry'));
      controller.select(failures);
      await controller.loadRound();
      await controller.loadRound();
      final retries = controller.streams.toList();
      controller.select([
        ...failures,
        ...List.generate(20, (i) => binding(i + 30, instance: 'busy')),
      ]);
      delay = true;
      final initial = controller.loadRound();
      expect(controller.lastRoundAccounts, 20);
      final waiting = retries.map(controller.retryStream).toList();
      for (var i = 0; i < 20; i++) {
        blocked[i].complete(page('initial$i'));
        await Future<void>.delayed(Duration.zero);
      }
      await initial;
      expect(controller.lastRoundAccounts, 20);
      for (var i = 20; i < 41; i++) {
        blocked[i].complete(page('retry$i'));
        await Future<void>.delayed(Duration.zero);
      }
      await Future.wait(waiting);
      expect(blocked.length, 41);
    },
  );
  test(
    'covered pages stop queued automatic calls but explicit viewer pagination resumes them',
    () async {
      final waiting = Completer<Map<String, dynamic>>();
      var calls = 0;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls++;
        return calls == 1 ? waiting.future : page('second');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([
        binding(1, instance: 'same'),
        binding(2, instance: 'same'),
      ]);
      final round = controller.loadRound();
      controller.setVisible(false);
      waiting.complete(page('first'));
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      expect(controller.works.single.id, 'first');
      final refs = await controller.loadSequence();
      await round;
      expect(calls, 2);
      expect(refs.map((w) => w.id), ['first', 'second']);
      controller.setVisible(true);
      expect(calls, 2);
    },
  );
  test(
    'ready work shares the three-slot budget with preparation without waiting for all slow instances',
    () async {
      var active = 0, maximum = 0, works = 0;
      final waiting = <Completer<SourceDescription>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        active++;
        maximum = active > maximum ? active : maximum;
        works++;
        active--;
        return page('ready');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final description = SourceDescription.fromJson({
        'operations': ['creatorWorks'],
      });
      final ready = controller.prepareInstance(
        'site1',
        () async => description,
        PluginCancellation(),
      );
      final slow = <Future<SourceDescription>>[];
      for (var i = 2; i <= 4; i++) {
        slow.add(
          controller.prepareInstance('site$i', () async {
            active++;
            maximum = active > maximum ? active : maximum;
            final done = Completer<SourceDescription>();
            waiting.add(done);
            final value = await done.future;
            active--;
            return value;
          }, PluginCancellation()),
        );
      }
      final round = ready.then((_) {
        controller.select([binding(1)]);
        return controller.loadRound();
      });
      await Future<void>.delayed(Duration.zero);
      expect(works, 1);
      expect(controller.works.single.id, 'ready');
      expect(maximum, lessThanOrEqualTo(3));
      for (final done in waiting) {
        done.complete(description);
      }
      await Future.wait(slow);
      await round;
    },
  );
  test(
    'reading freezes order when an initially slow response arrives',
    () async {
      final slow = Completer<Map<String, dynamic>>();
      final controller = MixedCreatorController((site, op, p, cancel) async {
        return site == 'site2' ? slow.future : page('read', date: '2026-10-01');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1), binding(2)]);
      final round = controller.loadRound(keepPosition: false);
      await Future<void>.delayed(Duration.zero);
      controller.beginReading();
      slow.complete(page('new', date: '2026-10-12'));
      await round;
      expect(controller.works.map((w) => w.id), ['read']);
      expect(controller.pendingCount, 1);
      controller.applyPending();
      expect(controller.works.map((w) => w.id), ['new', 'read']);
    },
  );
  test(
    'targeted retry preserves a failed cursor and does not request other entries',
    () async {
      var fail = false;
      final calls = <(String, Object?)>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls.add((site, p['cursor']));
        if (fail && site == 'site1') {
          throw const FormatException('failure');
        }
        return page('${calls.length}', cursor: 'next${calls.length}');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1), binding(2)]);
      await controller.loadRound();
      fail = true;
      await controller.loadRound();
      final failed = controller.streams.first;
      final cursor = failed.cursor;
      calls.clear();
      fail = false;
      await controller.retryStream(failed);
      expect(calls, [('site1', cursor)]);
    },
  );
  test(
    'partial refresh replaces only its entry and retains failed entries',
    () async {
      var refresh = false;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        if (refresh && p['type'] == 'manga') {
          throw const FormatException('failure');
        }
        return page('${p['type']}-${refresh ? 'new' : 'old'}');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final b = binding(1);
      controller.select([
        CreatorFeedBinding(b.creatorId, b.account, [
          for (final type in ['illust', 'manga'])
            CreatorWorkStream.fromJson({
              'id': type,
              'parameters': {'type': type},
            }),
        ]),
      ]);
      await controller.loadRound();
      await controller.loadRound();
      controller.applyPending();
      refresh = true;
      controller.reset();
      await controller.loadRound();
      expect(controller.works.map((w) => w.id), ['manga-old', 'illust-new']);
      await controller.loadRound();
      expect(controller.works.map((w) => w.id), ['manga-old', 'illust-new']);
    },
  );
  test(
    'access failure clears only that instance and prevents queued content restoring it',
    () async {
      var denied = false;
      final calls = <String>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls.add(site);
        if (denied && site == 'site1') {
          throw const PluginExecutionException(
            'access denied',
            code: 'permission',
          );
        }
        return page('${p['id']}', cursor: 'next');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([
        binding(1),
        binding(3, instance: 'site1'),
        binding(2),
      ]);
      await controller.loadRound();
      denied = true;
      calls.clear();
      await controller.loadRound();
      expect(controller.works.map((w) => w.instanceId), ['site2']);
      expect(calls.where((s) => s == 'site1'), hasLength(1));
      expect(
        controller.streams
            .where((s) => s.binding.account.instanceId == 'site1')
            .every((s) => s.error != null && s.cursor == null),
        true,
      );
    },
  );
  test(
    'refresh keeps old content and cursor on failure until that entry succeeds',
    () async {
      var phase = 0;
      final queries = <Map<String, dynamic>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        queries.add(p);
        if (phase == 1) {
          throw const PluginExecutionException('failure', code: 'network');
        }
        return page(
          phase == 0 ? 'old' : 'new',
          cursor: phase == 0 ? 'old-next' : 'new-next',
        );
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1)]);
      await controller.loadRound();
      phase = 1;
      controller.reset();
      expect(controller.works.single.id, 'old');
      await controller.loadRound();
      expect(controller.works.single.id, 'old');
      expect(controller.streams.single.cursor, 'old-next');
      phase = 2;
      controller.retry(controller.streams.single);
      await controller.loadRound();
      expect(queries.every((p) => !p.containsKey('cursor')), true);
      expect(controller.works.single.id, 'new');
      expect(controller.streams.single.cursor, 'new-next');
    },
  );
  test('adding a binding retains an unchanged in-flight request', () async {
    final waiting = Completer<Map<String, dynamic>>();
    PluginCancellation? original;
    final calls = <String>[];
    final controller = MixedCreatorController((site, op, p, cancel) async {
      calls.add(site);
      if (site == 'site1') {
        original = cancel;
        return waiting.future;
      }
      return page('other');
    }, isVisible: (_) => true);
    addTearDown(controller.dispose);
    controller.select([binding(1)]);
    final first = controller.loadRound();
    controller.select([binding(1), binding(2)]);
    expect(original!.isCancelled, false);
    final merged = controller.loadRound();
    await Future<void>.delayed(Duration.zero);
    expect(calls, ['site1', 'site2']);
    expect(controller.works.map((w) => w.id), ['other']);
    waiting.complete(page('original'));
    await first;
    await merged;
    expect(calls.where((s) => s == 'site1'), hasLength(1));
    expect(controller.works.map((w) => w.id), contains('original'));
  });
  test('fast results become visible before a slow source finishes', () async {
    final slow = Completer<Map<String, dynamic>>();
    final controller = MixedCreatorController((site, op, p, cancel) async {
      return site == 'site2' ? slow.future : page('fast');
    }, isVisible: (_) => true);
    addTearDown(controller.dispose);
    controller.select([binding(1), binding(2)]);
    final round = controller.loadRound();
    await Future<void>.delayed(Duration.zero);
    expect(controller.works.map((w) => w.id), ['fast']);
    expect(controller.busy, true);
    slow.complete(page('slow'));
    await round;
    expect(controller.works.map((w) => w.id), ['fast', 'slow']);
  });
  test(
    'multiple entries take turns and refresh resets completed cursors',
    () async {
      final calls = <Map<String, dynamic>>[];
      final controller = MixedCreatorController((site, op, p, c) async {
        calls.add(p);
        return page('work${calls.length}', cursor: 'page${calls.length}');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final b = binding(1);
      controller.select([
        CreatorFeedBinding(b.creatorId, b.account, [
          for (final type in ['illust', 'manga'])
            CreatorWorkStream.fromJson({
              'id': type,
              'parameters': {'type': type},
            }),
        ]),
      ]);
      for (var i = 0; i < 4; i++) {
        await controller.loadRound();
      }
      expect(calls.map((v) => v['type']), [
        'illust',
        'manga',
        'illust',
        'manga',
        'illust',
      ]);
      controller.reset();
      await controller.loadRound();
      expect(calls.last.containsKey('cursor'), false);
    },
  );
  test(
    'unblocking restores loaded metadata and sequence includes pending and filtered cursors',
    () async {
      var visible = false, calls = 0;
      final controller = MixedCreatorController((s, o, p, c) async {
        calls++;
        return page('$calls', cursor: calls < 3 ? '$calls' : null);
      }, isVisible: (_) => visible);
      addTearDown(controller.dispose);
      controller.select([binding(1)]);
      await controller.loadRound();
      expect(controller.works, isEmpty);
      visible = true;
      expect(controller.works.single.id, '1');
      expect(calls, 1);
      final sequence = GalleryWorkSequence.mixed(
        controller.works.map((w) => w.ref),
        loadMore: controller.loadSequence,
        hasMore: () => controller.mayHaveMore,
      );
      await controller.loadRound();
      expect(controller.pendingCount, 1);
      expect((await sequence.move(controller.works.first.ref, 1))!.id, '2');
      expect(calls, 2);
      final third = await sequence.move(WorkRef('site1', '2'), 1);
      expect(third!.id, '3');
      expect(sequence.exhausted, false);
    },
  );
  test(
    'rounds cap accounts at twenty and visit all accounts before cursors',
    () async {
      final calls = <Map<String, dynamic>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        calls.add(p);
        return page('${p['id']}', cursor: 'next');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select(List.generate(25, (i) => binding(i, instance: 'same')));
      await controller.loadRound();
      expect(calls.length, 20);
      expect(controller.lastRoundAccounts, 20);
      await controller.loadRound();
      expect(calls.length, 25);
      expect(calls.every((p) => !p.containsKey('cursor')), true);
      expect(controller.works.length, 25);
      expect(controller.pendingCount, 0);
      controller.applyPending();
      expect(controller.works.length, 25);
      await controller.loadRound();
      expect(calls.last['cursor'], 'next');
    },
  );
  test(
    'at most three in flight and one per instance; stale cancellation cannot restore removed accounts',
    () async {
      var active = 0, maxActive = 0;
      final sites = <String, int>{};
      final waiting = <Completer<Map<String, dynamic>>>[];
      final controller = MixedCreatorController((site, op, p, cancel) async {
        active++;
        sites[site] = (sites[site] ?? 0) + 1;
        expect(sites[site], 1);
        if (active > maxActive) maxActive = active;
        final done = Completer<Map<String, dynamic>>();
        waiting.add(done);
        try {
          return await done.future;
        } finally {
          active--;
          sites[site] = sites[site]! - 1;
        }
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([
        binding(0, instance: 'same'),
        binding(1, instance: 'same'),
        binding(2),
        binding(3),
      ]);
      final first = controller.loadRound();
      expect(waiting.length, 3);
      controller.select([binding(8, instance: 'same')]);
      await first;
      final next = controller.loadRound();
      expect(waiting.length, 3);
      for (final done in waiting.toList()) {
        done.complete(page('stale'));
      }
      await Future<void>.delayed(Duration.zero);
      expect(waiting.length, 4);
      waiting.last.complete(page('fresh'));
      await next;
      await Future<void>.delayed(Duration.zero);
      expect(maxActive, 3);
      expect(controller.works.single.id, 'fresh');
      expect(controller.ownerOf(controller.works.single.ref), 'author8');
    },
  );
  test(
    'full source refs dedupe, unknown time follows known, new arrivals stay pending',
    () async {
      var round = 0;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        if (p.containsKey('cursor')) {
          return page('new', date: '2026-10-09T10:00:00Z');
        }
        return {
          'items': [
            ...page(
              'same',
              date: site == 'site1' ? '2026-10-08' : null,
            )['items'],
            ...page('same')['items'],
          ],
          'cursor': 'next',
        };
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      controller.select([binding(1), binding(2)]);
      await controller.loadRound();
      await Future<void>.delayed(Duration.zero);
      expect(controller.works.length, 2);
      expect(controller.works.first.instanceId, 'site1');
      await controller.loadRound();
      round++;
      expect(controller.works.length, 2);
      expect(controller.pendingCount, 2);
      controller.applyPending(order: 'oldest');
      expect(controller.works.length, 4);
      expect(controller.works.last.data['postedAt'], isNull);
      expect(round, 1);
    },
  );
  test(
    'three filtered empty pages pause but can continue; failure stays per entry',
    () async {
      var n = 0;
      final controller = MixedCreatorController((site, op, p, cancel) async {
        if (site == 'site2') throw const FormatException('quota');
        return page('${n++}', cursor: '$n');
      }, isVisible: (_) => false);
      addTearDown(controller.dispose);
      controller.select([binding(1), binding(2)]);
      for (var i = 0; i < 3; i++) {
        await controller.loadRound();
      }
      expect(controller.streams.first.paused, true);
      expect(controller.streams.last.error, isA<FormatException>());
      expect(controller.hasMore, false);
      controller.retry(controller.streams.first);
      await controller.loadRound();
      expect(n, 4);
    },
  );
  test(
    'unchanged selections reuse cursors; account epoch changes drop its old content',
    () async {
      var calls = 0;
      final controller = MixedCreatorController((s, o, p, c) async {
        calls++;
        return page('work', cursor: '$calls');
      }, isVisible: (_) => true);
      addTearDown(controller.dispose);
      final first = binding(1);
      controller.select([first]);
      await controller.loadRound();
      controller.select([binding(1)]);
      expect(controller.streams.single.started, true);
      expect(controller.works.length, 1);
      controller.select([
        CreatorFeedBinding(
          first.creatorId,
          first.account,
          first.streams,
          epoch: 1,
        ),
      ]);
      expect(controller.works, isEmpty);
      expect(controller.streams.single.started, false);
    },
  );
}
