import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/core/local_snapshot.dart';

void main() {
  test(
    'a data change during a read schedules one fresh read without clearing the old value',
    () async {
      final gate = Completer<int>();
      final updated = Completer<void>();
      var reads = 0;
      final snapshot = LocalSnapshot<int>(
        (_) async => ++reads == 1 ? gate.future : Future.value(reads),
      );
      addTearDown(snapshot.dispose);
      snapshot.addListener(() {
        if (snapshot.data == 2 && !updated.isCompleted) updated.complete();
      });
      final pending = snapshot.refresh();
      await Future<void>.value();
      snapshot.markChanged();
      snapshot.markChanged();
      gate.complete(1);
      await pending;
      await updated.future;
      expect(reads, 2);
      expect(snapshot.data, 2);
    },
  );
  test(
    'refresh coalesces, preserves data on error and rejects cancelled results',
    () async {
      var count = 0;
      Completer<int>? gate;
      var fail = false;
      final snapshot = LocalSnapshot<int>((token) async {
        count++;
        if (fail) throw StateError('synthetic');
        return gate?.future ?? Future.value(count);
      });
      addTearDown(snapshot.dispose);
      await snapshot.refresh();
      expect(snapshot.data, 1);
      gate = Completer<int>();
      final old = snapshot.refresh();
      expect(snapshot.refresh(), same(old));
      await Future<void>.value();
      expect(snapshot.data, 1);
      snapshot.cancel();
      gate.complete(99);
      await old;
      expect(snapshot.data, 1);
      gate = null;
      fail = true;
      await snapshot.refresh();
      expect(snapshot.data, 1);
      expect(snapshot.error, isStateError);
      snapshot.invalidate();
      expect(snapshot.data, isNull);
      fail = false;
      await snapshot.refresh();
      expect(snapshot.error, isNull);
      expect(snapshot.needsRefresh, false);
    },
  );
  test(
    'synchronous loader failure can be retried; disposal cancels next batch',
    () async {
      var fail = true, reached = false;
      final gate = Completer<void>();
      final snapshot = LocalSnapshot<int>((token) {
        if (fail) throw StateError('synthetic');
        return gate.future.then((_) {
          token.check();
          reached = true;
          return 1;
        });
      });
      await snapshot.refresh();
      fail = false;
      final pending = snapshot.refresh();
      await Future<void>.value();
      snapshot.dispose();
      gate.complete();
      await pending;
      expect(reached, false);
    },
  );
}
