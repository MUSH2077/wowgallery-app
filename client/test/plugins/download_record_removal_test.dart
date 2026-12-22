import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

import '../support/download_list_fixture.dart';
import 'source_download_commit_test.dart';

void main() {
  test(
    'a failed removal preserves concurrent additions and blocks retry of its own record',
    () async {
      final f = await DownloadListFixture.create(history: 2);
      addTearDown(f.dispose);
      final gate = SaveGate(fail: true);
      f.store.gates.add(gate);
      final removed = expectLater(
        f.queue.removeRecord('history-0'),
        throwsStateError,
      );
      await gate.started.future;
      await f.queue.action('history-0', 'retry');
      expect(f.queue.taskListenable('history-0').value!.status, 'completed');
      final adding = f.queue.enqueue(
        imageWork('new-work'),
        assetIds: {'page-1'},
      );
      await untilQueue(
        () => f.queue.value.any((t) => t.ref.work.id == 'new-work'),
      );
      gate.release.complete();
      await removed;
      await adding;
      expect(f.queue.taskListenable('history-0').value, isNotNull);
      expect(f.store.load().any((t) => t.id == 'history-0'), isTrue);
      expect(f.store.load().any((t) => t.ref.work.id == 'new-work'), isTrue);
    },
  );
  test(
    'failed removal cannot leak through an earlier unrelated save',
    () async {
      final f = await DownloadListFixture.create(history: 4);
      addTearDown(f.dispose);
      final block = SaveGate(),
          previous = SaveGate(),
          removal = SaveGate(fail: true);
      f.store.gates.addAll([block, previous, removal]);
      final first = f.queue.action('history-0', 'cancel');
      await block.started.future;
      final second = f.queue.action('history-1', 'cancel');
      final removed = f.queue.removeRecord('history-2');
      final failed = expectLater(removed, throwsStateError);
      expect(f.queue.value.any((t) => t.id == 'history-2'), isTrue);
      f.progress(37);
      block.release.complete();
      await first;
      await previous.started.future;
      previous.release.complete();
      await second;
      await removal.started.future;
      expect(f.store.records.any((t) => t.id == 'history-2'), isTrue);
      removal.release.complete();
      await failed;
      expect(f.store.load().map((t) => t.id), f.queue.value.map((t) => t.id));
      expect(f.queue.taskListenable('active-0').value!.progress, .38);
    },
  );

  test(
    'adjacent concurrent failed removals retain order and unrelated progress',
    () async {
      final f = await DownloadListFixture.create(history: 5);
      addTearDown(f.dispose);
      final original = f.queue.value.map((t) => t.id).toList();
      final one = SaveGate(fail: true), two = SaveGate(fail: true);
      f.store.gates.addAll([one, two]);
      final a = expectLater(
        f.queue.removeRecord('history-1'),
        throwsStateError,
      );
      final b = expectLater(
        f.queue.removeRecord('history-2'),
        throwsStateError,
      );
      await one.started.future;
      f.progress(54);
      one.release.complete();
      await a;
      await two.started.future;
      two.release.complete();
      await b;
      expect(f.queue.value.map((t) => t.id), original);
      expect(f.store.load().map((t) => t.id), original);
      expect(f.queue.taskListenable('active-0').value!.progress, .55);
    },
  );

  test(
    'successful removal waits for commit, never deletes a file and survives restart',
    () async {
      final f = await DownloadListFixture.create(history: 3);
      addTearDown(f.dispose);
      final gate = SaveGate();
      f.store.gates.add(gate);
      final done = f.queue.removeRecord('history-1');
      await gate.started.future;
      expect(f.queue.taskListenable('history-1').value, isNotNull);
      gate.release.complete();
      await done;
      expect(f.queue.taskListenable('history-1').value, isNull);
      final restarted = SourceDownloadQueue(f.registry, f.store);
      addTearDown(restarted.dispose);
      expect(restarted.value.any((t) => t.id == 'history-1'), isFalse);
      expect(restarted.value.any((t) => t.id == 'history-0'), isTrue);
    },
  );

  test(
    'active records require explicit cancellation and failed bulk clear retains records',
    () async {
      final f = await DownloadListFixture.create(history: 4);
      addTearDown(f.dispose);
      await expectLater(f.queue.removeRecord('active-0'), throwsStateError);
      final gate = SaveGate(fail: true);
      f.store.gates.add(gate);
      final result = expectLater(
        f.queue.clearCompleted(instanceId: 'sample.one'),
        throwsStateError,
      );
      await gate.started.future;
      gate.release.complete();
      await result;
      expect(f.queue.value.where((t) => t.status == 'completed'), hasLength(4));
    },
  );
}
