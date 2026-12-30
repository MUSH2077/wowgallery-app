import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_read_queue.dart';

void main() {
  test('a waiting source gets the next borrowed visible slot', () async {
    final queue = SourceReadQueue<int>(
      limit: 4,
      perInstance: 2,
      visibleLimit: (id) => id == 'enabled' ? 4 : null,
    );
    final first = Completer<int>();
    final remaining = Completer<int>();
    final started = <String>[];
    Future<int> read(String id, int key) =>
        queue.run(id, key, ThumbnailReadToken(prefetch: false), (_) {
          started.add(id);
          return key == 0 ? first.future : remaining.future;
        });
    final reads = [
      for (var i = 0; i < 6; i++) read('enabled', i),
      read('other', 7),
    ];
    expect(started, List.filled(4, 'enabled'));
    first.complete(0);
    await reads.first;
    expect(started.last, 'other');
    remaining.complete(1);
    await Future.wait(reads);
  });

  test('only declared visible reads can borrow remaining slots', () async {
    final queue = SourceReadQueue<int>(
      limit: 4,
      perInstance: 2,
      visibleLimit: (id) => id == 'enabled' ? 4 : null,
    );
    final pending = Completer<int>();
    final started = <String>[];
    Future<int> start(String id, int i) => queue.run(id, i, CancelToken(), (_) {
      started.add(id);
      return pending.future;
    });
    final reads = [
      for (var i = 0; i < 3; i++) start('other', i),
      for (var i = 0; i < 5; i++) start('enabled', i),
    ];
    expect(started, ['other', 'other', 'enabled', 'enabled']);
    pending.complete(1);
    await Future.wait(reads);
    started.clear();
    final visible = [for (var i = 0; i < 5; i++) start('enabled', i)];
    expect(started, hasLength(4));
    await Future.wait(visible);
  });
  final cancelled = throwsA(
    isA<PluginExecutionException>().having((e) => e.code, 'code', 'cancelled'),
  );
  test(
    'visible work and promotion respect global, instance and prefetch bounds',
    () async {
      final queue = SourceReadQueue<int>(limit: 4, perInstance: 2);
      final started = <int>[];
      final release = List.generate(7, (_) => Completer<int>());
      final promotion = ThumbnailReadToken(prefetch: true);
      Future<int> start(String site, int n, {CancelToken? token}) =>
          queue.run(site, n, token ?? CancelToken(), (_) {
            started.add(n);
            return release[n].future;
          });
      final reads = [
        start('a', 0, token: ThumbnailReadToken(prefetch: true)),
        start('b', 1, token: promotion),
        start('a', 2),
        start('a', 3),
      ];
      expect(started, [0, 2]);
      promotion.promote();
      expect(started, [0, 2, 1]);
      reads.addAll([start('c', 4), start('d', 5), start('c', 6)]);
      expect(started, [0, 2, 1, 4]);
      release[4].complete(4);
      await reads[4];
      expect(started, [0, 2, 1, 4, 5]);
      for (var i = 0; i < release.length; i++) {
        if (i != 4) release[i].complete(i);
      }
      expect(await Future.wait(reads), [0, 1, 2, 3, 4, 5, 6]);
    },
  );
  test(
    'only last cancellation aborts, actual cleanup holds the slot',
    () async {
      final queue = SourceReadQueue<int>(
        limit: 1,
        perInstance: 1,
        maxWaiting: 1,
      );
      final a = CancelToken(), b = CancelToken();
      late CancelToken worker;
      final done = Completer<int>();
      int starts = 0;
      final first = queue.run('site', 1, a, (token) {
        worker = token;
        starts++;
        return done.future;
      });
      final second = queue.run(
        'site',
        1,
        b,
        (_) async => throw StateError('duplicate'),
      );
      final next = queue.run('other', 1, CancelToken(), (_) async => ++starts);
      await expectLater(
        queue.run('other', 2, CancelToken(), (_) async => 0),
        throwsA(
          isA<PluginExecutionException>().having(
            (e) => e.code,
            'code',
            'read_busy',
          ),
        ),
      );
      a.cancel();
      await expectLater(first, cancelled);
      expect(worker.isCancelled, false);
      b.cancel();
      await expectLater(second, cancelled);
      expect(worker.isCancelled, true);
      expect(starts, 1);
      done.complete(0);
      expect(await next, 2);
    },
  );
  test(
    'scope eviction skips queued reads and failures release capacity',
    () async {
      final queue = SourceReadQueue<int>(limit: 1, perInstance: 1);
      final release = Completer<int>();
      final first = queue.run('a', 1, CancelToken(), (_) => release.future);
      final evicted = queue.run(
        'b',
        1,
        CancelToken(),
        (_) async => fail('evicted read started'),
      );
      queue.cancel('b');
      await expectLater(evicted, cancelled);
      release.complete(3);
      expect(await first, 3);
      await expectLater(
        queue.run(
          'a',
          2,
          CancelToken(),
          (_) async => throw StateError('failure'),
        ),
        throwsStateError,
      );
      expect(await queue.run('a', 2, CancelToken(), (_) async => 7), 7);
      queue.close();
      await expectLater(
        queue.run('a', 3, CancelToken(), (_) async => 9),
        cancelled,
      );
    },
  );
}
