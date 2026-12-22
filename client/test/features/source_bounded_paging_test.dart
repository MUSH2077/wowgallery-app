import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/features/source_host/gallery_grid.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import 'package:wowgallery/plugins/gallery_continuation.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'source_entry_performance_test.dart' as entry;

void main() {
  testWidgets(
    'retrying a failed first page keeps detail navigation usable for the next page',
    (tester) async {
      final (registry, http) = await entry.fixture();
      http.identity.complete();
      http.feed.complete();
      await tester.pumpWidget(entry.browser(registry));
      await entry.settlePlugin(tester);
      http.failFeed = true;
      var refreshed = false;
      unawaited(
        tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator))
            .onRefresh()
            .then((_) => refreshed = true),
      );
      await entry.settlePlugin(tester, until: () => refreshed);
      expect(refreshed, true);
      final sliver = tester.widget<SourceWorkSliver>(
        find.byType(SourceWorkSliver),
      );
      final sequence = GalleryWorkSequence(
        'sample.one',
        [for (var i = 0; i < 20; i++) WorkRef('sample.one', '1-$i')],
        loadMore: sliver.loadMore,
        isAllowed: sliver.isAllowed,
        continuation: sliver.continuation,
        resume: sliver.resume,
        loadedRefs: sliver.loadedRefs,
      );
      expect(sequence.status.state, GalleryContinuationState.failed);
      http.failFeed = false;
      var resumed = false;
      unawaited(sequence.retryContinuation().then((_) => resumed = true));
      await entry.settlePlugin(tester, until: () => resumed);
      expect(resumed, true);
      expect(sequence.status.state, GalleryContinuationState.ready);
      expect(
        (await sequence.move(const WorkRef('sample.one', '1-19'), 1))?.id,
        '3-0',
      );
      WorkRef? next;
      var advanced = false;
      unawaited(
        sequence.move(const WorkRef('sample.one', '3-19'), 1).then((value) {
          next = value;
          advanced = true;
        }),
      );
      await entry.settlePlugin(tester, until: () => advanced);
      expect(next?.id, '4-0');
      expect(http.pages, 4);
      await tester.pumpWidget(const SizedBox.shrink());
      await registry.disposeCache();
    },
  );
  testWidgets(
    'a final page arriving after detail opens remains reachable without a new request',
    (tester) async {
      final (registry, http) = await entry.fixture();
      http.identity.complete();
      http.feed.complete();
      await tester.pumpWidget(entry.browser(registry));
      await entry.settlePlugin(tester);
      final sliver = tester.widget<SourceWorkSliver>(
        find.byType(SourceWorkSliver),
      );
      final sequence = GalleryWorkSequence(
        'sample.one',
        [for (var i = 0; i < 20; i++) WorkRef('sample.one', '1-$i')],
        loadMore: sliver.loadMore,
        continuation: sliver.continuation,
        loadedRefs: sliver.loadedRefs,
      );
      http.finalPage = true;
      var done = false;
      unawaited(sliver.loadMore!().then((_) => done = true));
      await entry.settlePlugin(tester, until: () => done);
      expect(done, true);
      expect(sequence.status.state, GalleryContinuationState.ended);
      expect(
        (await sequence.move(const WorkRef('sample.one', '1-19'), 1))?.id,
        '2-0',
      );
      expect(http.pages, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await registry.disposeCache();
    },
  );
  testWidgets('an old detail sequence cannot retry using a changed account', (
    tester,
  ) async {
    final (registry, http) = await entry.fixture();
    http.identity.complete();
    http.feed.complete();
    await tester.pumpWidget(entry.browser(registry));
    await entry.settlePlugin(tester);
    final sliver = tester.widget<SourceWorkSliver>(
      find.byType(SourceWorkSliver),
    );
    final reads = http.pages;
    await registry.invalidateAccount('sample.one', revokeFavoriteCovers: false);
    await expectLater(sliver.resume!(), throwsA(isA<FormatException>()));
    expect(http.pages, reads);
    await tester.pumpWidget(const SizedBox.shrink());
    await registry.disposeCache();
  });
  testWidgets(
    'repeated visible posts pause the shared sequence instead of reporting an error',
    (tester) async {
      final (registry, http) = await entry.fixture();
      http.duplicatePosts = true;
      http.identity.complete();
      http.feed.complete();
      await tester.pumpWidget(entry.browser(registry));
      await entry.settlePlugin(tester);
      final sliver = tester.widget<SourceWorkSliver>(
        find.byType(SourceWorkSliver),
      );
      final sequence = GalleryWorkSequence(
        'sample.one',
        [const WorkRef('sample.one', '1-0')],
        loadMore: sliver.loadMore,
        isAllowed: (v) => v.id == '1-0',
        hasMore: sliver.hasMore,
        continuation: sliver.continuation,
        resume: sliver.resume,
      );
      WorkRef? result;
      var done = false;
      unawaited(
        sequence.move(sequence.refs.first, 1).then((value) {
          result = value;
          done = true;
        }),
      );
      await entry.settlePlugin(tester, until: () => done);
      expect(done, true);
      expect(result, isNull);
      expect(sequence.status.state, GalleryContinuationState.paused);
      expect(http.pages, 7);
      expect(sequence.exhausted, false);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await entry.settlePlugin(tester, ticks: 5);
      await registry.disposeCache();
    },
  );
}
