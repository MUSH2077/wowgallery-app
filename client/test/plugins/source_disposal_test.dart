import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/source_disposal.dart';

void main() {
  test(
    'every owner starts synchronously and all failures remain observable after settlement',
    () async {
      final started = <String>[];
      final release = Completer<void>();
      final first = StateError('synthetic synchronous failure');
      final second = StateError('synthetic asynchronous failure');
      final closing = settleSourceClosures({
        'first': () {
          started.add('first');
          throw first;
        },
        'pending': () {
          started.add('pending');
          return release.future;
        },
        'second': () async {
          started.add('second');
          throw second;
        },
        'tail': () {
          started.add('tail');
        },
      });
      expect(started, ['first', 'pending', 'second', 'tail']);
      var settled = false;
      final observed = closing.then<void>(
        (_) {
          settled = true;
        },
        onError: (Object _, StackTrace __) {
          settled = true;
        },
      );
      final rejected = expectLater(
        closing,
        throwsA(
          isA<SourceCloseFailures>()
              .having((error) => error.failures.keys.toSet(), 'all owners', {
                'first',
                'second',
              })
              .having(
                (error) => error.failures['first']!.error,
                'original first',
                same(first),
              )
              .having(
                (error) => error.failures['second']!.error,
                'original second',
                same(second),
              ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(settled, false);
      release.complete();
      await rejected;
      await observed;
    },
  );
  test('a sole failure retains its exact error object', () async {
    final error = StateError('synthetic cleanup failure');
    await expectLater(
      settleSourceClosures({'owner': () => throw error}),
      throwsA(same(error)),
    );
  });
  test('successful close waits for every actual owner future', () async {
    final one = Completer<void>(), two = Completer<void>();
    var settled = false;
    final closing =
        settleSourceClosures({
          'one': () => one.future,
          'two': () => two.future,
        }).then((_) {
          settled = true;
        });
    one.complete();
    await Future<void>.delayed(Duration.zero);
    expect(settled, false);
    two.complete();
    await closing;
    expect(settled, true);
  });
}
