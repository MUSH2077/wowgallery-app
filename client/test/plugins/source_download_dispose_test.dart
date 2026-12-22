import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

import '../features/source_host_test.dart' show fixture;
import 'source_download_commit_test.dart'
    show
        ControlledDownloadStore,
        ControlledMediaRegistry,
        SaveGate,
        imageWork,
        untilQueue;

class _ObservedStore extends ControlledDownloadStore {
  _ObservedStore(super.preferences);
  var finished = 0;

  @override
  Future<void> save(List<SourceDownload> tasks) async {
    try {
      await super.save(tasks);
    } finally {
      finished++;
    }
  }
}

Future<void> _settleWorker(_ObservedStore store) async {
  await untilQueue(() => store.finished == store.writes.length);
  // Allow the worker's continuation after the observed save to finish too.
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final failSave in [false, true]) {
    test(
      'dispose during terminal save retains durable result ($failSave)',
      () async {
        final registry = ControlledMediaRegistry((await fixture()).store);
        final store = _ObservedStore(registry.store.preferences);
        final queue = SourceDownloadQueue(registry, store);
        var disposed = false;
        addTearDown(() {
          if (!disposed) queue.dispose();
        });
        var notifications = 0;
        queue.addListener(() => notifications++);
        await queue.enqueue(
          imageWork('terminal-dispose'),
          assetIds: {'page-0'},
        );
        await untilQueue(() => registry.attempts.length == 1);
        final gate = SaveGate(fail: failSave);
        store.gates.add(gate);
        registry.attempts.single.fail();
        await gate.started.future;
        expect(queue.value.single.status, 'failed');
        final before = notifications;
        queue.dispose();
        disposed = true;
        gate.release.complete();
        await _settleWorker(store);
        expect(notifications, before);
        expect(registry.attempts, hasLength(1));
        expect(store.records.single.status, failSave ? 'running' : 'failed');
        if (failSave) {
          expect(queue.persistenceError, contains('下载记录保存失败'));
        }
      },
    );
  }

  test(
    'dispose during a failed running save does not revive the queue',
    () async {
      final registry = ControlledMediaRegistry((await fixture()).store);
      final store = _ObservedStore(registry.store.preferences);
      final queued = SaveGate()..release.complete();
      final running = SaveGate(fail: true);
      store.gates.addAll([queued, running]);
      final queue = SourceDownloadQueue(registry, store);
      var disposed = false;
      addTearDown(() {
        if (!disposed) queue.dispose();
      });
      var notifications = 0;
      queue.addListener(() => notifications++);
      await queue.enqueue(imageWork('running-dispose'), assetIds: {'page-0'});
      await running.started.future;
      expect(store.records.single.status, 'queued');
      final before = notifications;
      queue.dispose();
      disposed = true;
      running.release.complete();
      await _settleWorker(store);
      expect(notifications, before);
      expect(registry.attempts, isEmpty);
      expect(store.records.single.status, 'queued');
      expect(queue.persistenceError, contains('下载状态保存失败'));
    },
  );

  test(
    'dispose during successful running save cannot dispatch the next page',
    () async {
      final registry = ControlledMediaRegistry((await fixture()).store);
      final store = _ObservedStore(registry.store.preferences);
      final queued = SaveGate()..release.complete();
      final running = SaveGate();
      store.gates.addAll([queued, running]);
      final queue = SourceDownloadQueue(registry, store);
      var disposed = false;
      addTearDown(() {
        if (!disposed) queue.dispose();
      });
      var notifications = 0;
      queue.addListener(() => notifications++);
      await queue.enqueue(
        imageWork('next-page-dispose'),
        assetIds: {'page-0', 'page-1'},
      );
      await running.started.future;
      final before = notifications;
      queue.dispose();
      disposed = true;
      running.release.complete();
      await _settleWorker(store);
      expect(notifications, before);
      expect(registry.attempts, isEmpty);
      expect(store.writes, hasLength(2));
      expect(store.records.map((task) => task.status), ['running', 'queued']);
      expect(queue.persistenceError, isNull);
    },
  );

  test(
    'failed addition after disposal retains its original storage error',
    () async {
      final registry = ControlledMediaRegistry((await fixture()).store);
      final store = _ObservedStore(registry.store.preferences);
      final gate = SaveGate(fail: true);
      store.gates.add(gate);
      final queue = SourceDownloadQueue(registry, store);
      var disposed = false;
      addTearDown(() {
        if (!disposed) queue.dispose();
      });
      final adding = queue.enqueue(
        imageWork('pending-dispose'),
        assetIds: {'page-0'},
      );
      final failed = expectLater(
        adding,
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Injected storage failure',
          ),
        ),
      );
      await gate.started.future;
      queue.dispose();
      disposed = true;
      gate.release.complete();
      await failed;
      expect(store.records, isEmpty);
      expect(store.writes, hasLength(1));
      expect(registry.attempts, isEmpty);
      expect(queue.persistenceError, contains('下载任务保存失败'));
    },
  );

  test(
    'a disposed failed addition cannot leak into another durable batch',
    () async {
      final registry = ControlledMediaRegistry((await fixture()).store);
      final store = _ObservedStore(registry.store.preferences);
      final gate = SaveGate(fail: true);
      store.gates.add(gate);
      final queue = SourceDownloadQueue(registry, store);
      var disposed = false;
      addTearDown(() {
        if (!disposed) queue.dispose();
      });
      final first = queue.enqueue(
        imageWork('failed-batch'),
        assetIds: {'page-0'},
      );
      final failed = expectLater(first, throwsStateError);
      await gate.started.future;
      final second = queue.enqueue(
        imageWork('kept-batch'),
        assetIds: {'page-0'},
      );
      await untilQueue(() => queue.value.length == 2);
      queue.dispose();
      disposed = true;
      gate.release.complete();
      await failed;
      expect((await second).added, 1);
      await _settleWorker(store);
      expect(store.records.map((task) => task.ref.work.id), ['kept-batch']);
      expect(store.writes, hasLength(2));
      expect(registry.attempts, isEmpty);
    },
  );

  for (final failAddition in [true, false]) {
    test(
      'disposed removal preserves durable omissions ($failAddition)',
      () async {
        final registry = ControlledMediaRegistry((await fixture()).store);
        final store = _ObservedStore(registry.store.preferences);
        final queue = SourceDownloadQueue(registry, store);
        var disposed = false;
        addTearDown(() {
          if (!disposed) queue.dispose();
        });
        queue.value = [
          SourceDownload(
            id: 'old',
            ref: AssetRef(imageWork('old').ref, 'page-0'),
            fileName: 'old.png',
            mimeType: 'image/png',
            status: 'completed',
          ),
        ];
        store.records = List.of(queue.value);
        final gate = SaveGate(fail: failAddition);
        store.gates.add(gate);
        late Future<void> removing;
        late Future<Object?> adding;
        if (failAddition) {
          final pending = queue.enqueue(
            imageWork('failed-before-remove'),
            assetIds: {'page-0'},
          );
          adding = expectLater(pending, throwsStateError);
          await gate.started.future;
          removing = queue.removeRecord('old');
        } else {
          removing = queue.removeRecord('old');
          await gate.started.future;
          adding = queue.enqueue(
            imageWork('kept-after-remove'),
            assetIds: {'page-0'},
          );
          await untilQueue(() => queue.value.length == 2);
        }
        queue.dispose();
        disposed = true;
        gate.release.complete();
        await adding;
        await removing;
        await _settleWorker(store);
        expect(
          store.records.map((task) => task.ref.work.id),
          failAddition ? isEmpty : ['kept-after-remove'],
        );
        expect(store.writes, hasLength(2));
        expect(registry.attempts, isEmpty);
      },
    );
  }

  if (Platform.isAndroid) {
    test(
      'dispose while native foreground stop settles cannot notify',
      () async {
        const storage = MethodChannel('io.wowgallery.wowgallery/local_storage');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final stopping = Completer<void>(), stopped = Completer<void>();
        final methods = <String>[];
        messenger.setMockMethodCallHandler(storage, (call) async {
          methods.add(call.method);
          if (call.method == 'stopDownloadForeground') {
            stopping.complete();
            await stopped.future;
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
        final registry = ControlledMediaRegistry((await fixture()).store);
        final store = _ObservedStore(registry.store.preferences);
        final queue = SourceDownloadQueue(registry, store);
        var disposed = false;
        addTearDown(() {
          if (!disposed) queue.dispose();
        });
        var notifications = 0;
        queue.addListener(() => notifications++);
        await queue.enqueue(imageWork('stop-dispose'), assetIds: {'page-0'});
        await untilQueue(() => registry.attempts.length == 1);
        registry.attempts.single.fail();
        await stopping.future.timeout(const Duration(seconds: 5));
        final before = notifications;
        queue.dispose();
        disposed = true;
        stopped.complete();
        await _settleWorker(store);
        expect(notifications, before);
        expect(
          methods.where((method) => method == 'stopDownloadForeground'),
          hasLength(1),
        );
        expect(store.records.single.status, 'failed');
      },
    );
  }
}
