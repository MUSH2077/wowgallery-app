import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/paged_feed_controller.dart';
import 'package:wowgallery/features/source_host/surface/surface_controller.dart';

void main() {
  test('shouldPrefetchNextPage uses 1.5 viewport lookahead', () {
    final near = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 2000,
      pixels: 1200,
      viewportDimension: 600,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 2.0,
    );
    // extentAfter = 800 <= 600 * 1.5 (900)
    expect(shouldPrefetchNextPage(near), isTrue);

    final far = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 2000,
      pixels: 500,
      viewportDimension: 600,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 2.0,
    );
    // extentAfter = 1500 > 900
    expect(shouldPrefetchNextPage(far), isFalse);
  });

  test(
    'PagedMediaFeedController deduplicates, blocks cursor loops, throttles empty pages, and keeps data on refresh error',
    () async {
      final calls = <Object?>[];
      var failRefresh = false;

      final controller = PagedMediaFeedController<Map<String, dynamic>>(
        keyOf: (item) => item['id']?.toString(),
        excludedKeys: const {'self'},
        maxEmptyPages: 2,
        fetchPage: (cursor, _) async {
          calls.add(cursor);
          if (failRefresh && cursor == null) {
            throw StateError('network down');
          }
          if (cursor == null) {
            return const PagedFeedPage(
              items: [
                {'id': 'self'},
                {'id': 'a'},
                {'id': 'b'},
                {'id': 'a'},
              ],
              nextCursor: 'p2',
            );
          }
          if (cursor == 'p2') {
            return const PagedFeedPage(
              items: [
                {'id': 'b'},
                {'id': 'c'},
              ],
              nextCursor: 'p3',
            );
          }
          if (cursor == 'p3') {
            return const PagedFeedPage(items: [], nextCursor: 'p4');
          }
          if (cursor == 'p4') {
            return const PagedFeedPage(items: [], nextCursor: 'p5');
          }
          if (cursor == 'p5') {
            return const PagedFeedPage(items: [], nextCursor: 'p2');
          }
          return const PagedFeedPage(items: []);
        },
      );
      addTearDown(controller.dispose);

      await controller.loadNext();
      expect(controller.items.map((e) => e['id']).toList(), ['a', 'b']);
      expect(controller.cursor, 'p2');

      await controller.loadNext();
      expect(controller.items.map((e) => e['id']).toList(), ['a', 'b', 'c']);
      expect(controller.cursor, 'p3');

      await controller.loadNext();
      expect(controller.emptyPages, 1);
      expect(controller.canAutoLoad, isTrue);

      await controller.loadNext();
      expect(controller.emptyPages, 2);
      expect(controller.pausedOnEmptyPages, isTrue);
      expect(controller.canAutoLoad, isFalse);

      // Resuming on a cursor cycle ('p2' already seen) clears cursor cleanly.
      controller.resumeFromEmptyPages();
      await controller.loadNext();
      expect(controller.cursor, isNull);
      expect(controller.pausedOnEmptyPages, isFalse);

      // Failed refresh keeps existing items visible.
      failRefresh = true;
      await controller.refresh(keepPrevious: true);
      expect(controller.error, isA<StateError>());
      expect(controller.items.map((e) => e['id']).toList(), ['a', 'b', 'c']);
    },
  );

  test(
    'PagedMediaFeedController discards stale responses after reset',
    () async {
      final firstPage = Completer<PagedFeedPage<String>>();
      var count = 0;
      final controller = PagedMediaFeedController<String>(
        fetchPage: (_, _) {
          count++;
          if (count == 1) return firstPage.future;
          return Future.value(const PagedFeedPage(items: ['fresh']));
        },
      );
      addTearDown(controller.dispose);

      final pending = controller.loadNext();
      controller.reset();
      await controller.loadNext();

      firstPage.complete(const PagedFeedPage(items: ['stale']));
      await pending;

      expect(controller.items, ['fresh']);
    },
  );

  test('SurfaceController keeps previous view when refresh fails', () async {
    var fail = false;
    final controller = SurfaceController(
      surfaceId: 'home',
      loader:
          ({
            required surfaceId,
            required params,
            required state,
            required cancellation,
          }) async {
            if (fail) throw StateError('offline');
            return {
              'schemaVersion': 1,
              'surfaceId': 'home',
              'title': 'Home',
              'layout': {
                'body': [
                  {
                    'id': 'grid',
                    'type': 'grid',
                    'items': [
                      {'itemId': '1', 'title': 'First'},
                    ],
                  },
                ],
              },
            };
          },
      actionInvoker:
          ({
            required surfaceId,
            required event,
            required payload,
            required state,
            required cancellation,
          }) async => throw StateError('page error'),
    );
    addTearDown(controller.dispose);

    await controller.load();
    expect(controller.phase, SurfaceLoadPhase.ready);
    expect(controller.view?.title, 'Home');

    fail = true;
    await controller.load(keepPrevious: true);
    expect(controller.phase, SurfaceLoadPhase.ready);
    expect(controller.view?.title, 'Home');
    expect(controller.errorMessage, contains('offline'));

    await controller.dispatchEvent('load_more', isPagination: true);
    expect(controller.paginationError, contains('page error'));
    expect(controller.phase, SurfaceLoadPhase.ready);
  });
}
