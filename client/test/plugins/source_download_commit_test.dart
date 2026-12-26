import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/preference_store.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

import '../features/source_host_test.dart'
    show fixture, FixtureRegistry, QueuePreferences;
import 'source_downloads_test.dart' show PausedQueue;

class _DelayedDeclaration extends ControlledMediaRegistry {
  _DelayedDeclaration(super.store);
  final entered = Completer<void>(), release = Completer<void>();
  int inspections = 0;
  @override
  Future<SourceDescription> localSpecification(
    String id, {
    PluginCancellation? cancellation,
  }) async {
    inspections++;
    if (inspections == 1) {
      entered.complete();
      await release.future;
    }
    return SourceDescription.fromJson({
      'operations': ['resolveMedia'],
    });
  }
}

class SaveGate {
  SaveGate({this.fail = false});
  final bool fail;
  final started = Completer<void>();
  final release = Completer<void>();
}

/// Each gate controls one actual save; records model the last durable write.
class ControlledDownloadStore extends SourceDownloadStore {
  ControlledDownloadStore(super.preferences);
  final gates = <SaveGate>[];
  final writes = <List<SourceDownload>>[];
  List<SourceDownload> records = [];

  @override
  List<SourceDownload> load() => List.of(records);

  @override
  Future<void> save(List<SourceDownload> tasks) async {
    final snapshot = List<SourceDownload>.of(tasks);
    writes.add(snapshot);
    if (gates.isNotEmpty) {
      final gate = gates.removeAt(0);
      gate.started.complete();
      await gate.release.future;
      if (gate.fail) throw StateError('Injected storage failure');
    }
    records = snapshot;
  }
}

class ThrowingQueuePreferences extends QueuePreferences {
  @override
  Future<bool> setValue(String type, String key, Object value) {
    if (this.fail && key.endsWith(SourceDownloadStore.key)) {
      throw StateError('Injected platform write exception');
    }
    return super.setValue(type, key, value);
  }
}

class RecoveryPreferences extends QueuePreferences {
  bool failRead = false;
  SaveGate? readGate;
  @override
  Future<Map<String, Object>> getAll() async {
    if (failRead) throw StateError('Injected recovery read failure');
    final snapshot = await super.getAll();
    final gate = readGate;
    if (gate != null) {
      readGate = null;
      gate.started.complete();
      await gate.release.future;
    }
    return snapshot;
  }
}

Future<void> seedPreferences(
  FixtureRegistry registry,
  QueuePreferences platform,
) async {
  for (final key in registry.store.preferences.getKeys()) {
    await platform.setValue(
      'String',
      'flutter.$key',
      registry.store.preferences.get(key)!,
    );
  }
  SharedPreferencesStorePlatform.instance = platform;
}

SourceWork imageWork(String id) => SourceWork.fromJson('sample.one', {
  'id': id,
  'assets': [
    for (var i = 0; i < 3; i++) {'id': 'page-$i', 'mimeType': 'image/png'},
  ],
});

SourceWork workFor(String kind, String id) {
  if (kind == 'image') return imageWork(id);
  return SourceWork.fromJson('sample.one', {
    'id': id,
    'creator': {'id': 'artist'},
    if (kind != 'video') 'animation': {'assetId': 'frames'},
    'assets': [
      if (kind == 'video')
        {
          'id': 'video',
          'mediaKind': 'video',
          'mimeType': 'video/mp4',
          'variants': [
            {
              'id': 'original',
              'mimeType': 'video/mp4',
              'purposes': ['download'],
            },
          ],
        },
    ],
  });
}

Future<void> enqueueKind(
  SourceDownloadQueue queue,
  String kind,
  SourceWork work,
) => kind == 'video'
    ? queue.enqueueVideo(work, 'video', 'original')
    : queue.enqueue(work, format: kind == 'gif' ? 'gif' : 'original');

class MediaAttempt {
  MediaAttempt(this.ref, this.progress);
  final AssetRef ref;
  final void Function(int, int)? progress;
  final result = Completer<File>();
  void fail() => result.completeError(
    const FileSystemException('Synthetic network failure'),
  );
}

class ControlledMediaRegistry extends FixtureRegistry {
  ControlledMediaRegistry(super.store, {this.onAttempt});
  final void Function(int)? onAttempt;
  final attempts = <MediaAttempt>[];
  @override
  Future<File> media(
    AssetRef ref, {
    Map<String, dynamic>? hint,
    CancelToken? cancellation,
    void Function(int, int)? onProgress,
    bool fresh = false,
    String? expectedMimeType,
  }) {
    final attempt = MediaAttempt(ref, onProgress);
    attempts.add(attempt);
    onAttempt?.call(attempts.length);
    return attempt.result.future;
  }
}

Future<void> flushQueue() => Future<void>.delayed(Duration.zero);

Future<void> untilQueue(
  bool Function() ready, {
  String Function()? diagnostics,
}) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 5)) {
      fail(
        diagnostics?.call() ??
            'Download queue did not reach the expected state',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  test(
    'failed multi-page addition leaves no ghost and can be retried',
    () async {
      final registry = await fixture();
      final store = ControlledDownloadStore(registry.store.preferences);
      final gate = SaveGate(fail: true);
      store.gates.add(gate);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);

      final adding = queue.enqueue(
        imageWork('pages'),
        assetIds: {'page-1', 'page-2'},
      );
      final failed = expectLater(adding, throwsStateError);
      await gate.started.future;
      expect(queue.value.map((t) => t.fileName), [
        'sample_pages_2.png',
        'sample_pages_3.png',
      ]);
      gate.release.complete();
      await failed;
      expect(queue.value, isEmpty);
      expect(store.load(), isEmpty);

      await queue.enqueue(imageWork('pages'), assetIds: {'page-1', 'page-2'});
      expect(queue.value.map((t) => t.ref.id), ['page-1', 'page-2']);
      expect(store.load().map((t) => t.ref.id), ['page-1', 'page-2']);
    },
  );

  test('a slow cold declaration cannot reorder simultaneous batches', () async {
    final registry = _DelayedDeclaration((await fixture()).store);
    final store = ControlledDownloadStore(registry.store.preferences);
    final queue = PausedQueue(registry, store);
    addTearDown(queue.dispose);
    final first = queue.enqueue(imageWork('first'));
    await registry.entered.future;
    final second = queue.enqueue(imageWork('second'));
    try {
      await flushQueue();
      expect(queue.value, hasLength(6));
      expect(store.writes, isEmpty);
    } finally {
      registry.release.complete();
    }
    await Future.wait([first, second]);
    expect(store.writes, hasLength(2));
    expect(store.writes.first.map((v) => v.ref.work.id).toSet(), {'first'});
    expect(store.records.map((v) => v.ref.work.id).toSet(), {
      'first',
      'second',
    });
  });

  test('successful writes exclude other batches that later fail', () async {
    final registry = await fixture();
    final store = ControlledDownloadStore(registry.store.preferences);
    final blocker = SaveGate(),
        success = SaveGate(),
        failure = SaveGate(fail: true);
    store.gates.addAll([blocker, success, failure]);
    final queue = PausedQueue(registry, store);
    addTearDown(queue.dispose);
    queue.value = [
      const SourceDownload(
        id: 'existing',
        ref: AssetRef(WorkRef('sample.one', 'old'), 'old'),
        fileName: 'old.png',
        mimeType: 'image/png',
      ),
    ];
    final pause = queue.action('existing', 'pause');
    await blocker.started.future;
    final first = queue.enqueue(imageWork('accepted'));
    final second = queue.enqueue(imageWork('rejected'));
    final failed = expectLater(second, throwsStateError);
    expect(queue.value.map((t) => t.id).toSet(), hasLength(7));
    blocker.release.complete();
    await success.started.future;
    success.release.complete();
    await failure.started.future;
    failure.release.complete();
    await Future.wait([pause, first, failed]);
    expect(queue.value.map((t) => t.ref.work.id), [
      'old',
      'accepted',
      'accepted',
      'accepted',
    ]);
    expect(store.load().map((t) => t.ref.work.id), [
      'old',
      'accepted',
      'accepted',
      'accepted',
    ]);
    expect(store.writes[1].map((t) => t.ref.work.id), [
      'old',
      'accepted',
      'accepted',
      'accepted',
    ]);
  });

  for (final kind in ['image', 'gif', 'zip', 'video']) {
    test('$kind cannot resolve media before its failed commit', () async {
      final registry = ControlledMediaRegistry((await fixture()).store);
      final store = ControlledDownloadStore(registry.store.preferences);
      final gate = SaveGate(fail: true);
      store.gates.add(gate);
      final queue = SourceDownloadQueue(registry, store);
      addTearDown(queue.dispose);
      final adding = enqueueKind(queue, kind, workFor(kind, 'pending'));
      final failed = expectLater(adding, throwsStateError);
      await gate.started.future;
      final pumping = queue.pump();
      await flushQueue();
      final statuses = queue.value.map((t) => t.status).toList();
      gate.release.complete();
      await Future.wait([pumping, failed]);
      expect(statuses, everyElement('queued'));
      expect(registry.attempts, isEmpty);
      expect(queue.value, isEmpty);
      expect(store.load(), isEmpty);
    });

    for (final throws in [false, true]) {
      test(
        '$kind rolls back when preferences ${throws ? 'throw' : 'return false'} and retries',
        () async {
          final registry = await fixture();
          final platform = throws
              ? ThrowingQueuePreferences()
              : QueuePreferences();
          await seedPreferences(registry, platform);
          platform.fail = true;
          final store = SourceDownloadStore(registry.store.preferences);
          final queue = PausedQueue(registry, store);
          addTearDown(queue.dispose);
          final work = workFor(kind, 'rejected');
          await expectLater(enqueueKind(queue, kind, work), throwsStateError);
          expect(queue.value, isEmpty);
          expect(store.load(), isEmpty);
          final recreated = PausedQueue(registry, store);
          expect(recreated.value, isEmpty);
          recreated.dispose();
          // Reload the backing store, rather than accepting the preferences cache
          // as evidence that a failed platform write reached durable storage.
          await store.preferences.reload();
          expect(store.load(), isEmpty);
          platform.fail = false;
          await enqueueKind(queue, kind, work);
          await store.preferences.reload();
          expect(
            store.load().map((t) => t.ref.id),
            queue.value.map((t) => t.ref.id),
          );
          expect(queue.value, hasLength(kind == 'image' ? 3 : 1));
        },
      );
    }
  }

  test(
    'failed cache recovery keeps confirmed records when recreating the queue',
    () async {
      final registry = await fixture();
      final platform = RecoveryPreferences();
      await seedPreferences(registry, platform);
      final store = SourceDownloadStore(registry.store.preferences);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      await queue.enqueue(workFor('zip', 'confirmed'));
      platform.fail = true;
      platform.failRead = true;
      await expectLater(queue.enqueue(imageWork('rejected')), throwsStateError);
      expect(queue.value.single.ref.work.id, 'confirmed');
      expect(store.load().single.ref.work.id, 'confirmed');
      final recreated = PausedQueue(registry, store);
      expect(recreated.value.single.ref.work.id, 'confirmed');
      recreated.dispose();
      platform.fail = false;
      platform.failRead = false;
      await queue.enqueue(workFor('gif', 'rejected'), format: 'gif');
      expect(store.load().map((t) => t.ref.work.id), ['confirmed', 'rejected']);
    },
  );

  test(
    'download cache recovery cannot overwrite a newer successful setting',
    () async {
      final registry = await fixture();
      final platform = RecoveryPreferences();
      await seedPreferences(registry, platform);
      final preferences = registry.store.preferences;
      await commitLocalPreference(preferences, 'unrelated_setting', 1);
      final store = SourceDownloadStore(preferences);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      final recovery = SaveGate();
      platform.readGate = recovery;
      platform.fail = true;
      final failed = expectLater(
        queue.enqueue(imageWork('rejected')),
        throwsStateError,
      );
      // The fixed path finishes without reloading the global cache. An old
      // implementation instead blocks after reading its stale getAll snapshot.
      await Future.any([recovery.started.future, failed]);
      await preferences.setInt('unrelated_setting', 2);
      recovery.release.complete();
      await failed;
      expect(readLocalPreference<int>(preferences, 'unrelated_setting'), 2);
      expect(preferences.getInt('unrelated_setting'), 2);
      expect(recovery.started.isCompleted, isFalse);
      expect(store.load(), isEmpty);
    },
  );

  test(
    'cancelled pending reference can be added again while its first commit fails',
    () async {
      final registry = await fixture();
      final store = ControlledDownloadStore(registry.store.preferences);
      final gate = SaveGate(fail: true);
      store.gates.add(gate);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      final work = workFor('zip', 'same');
      final first = queue.enqueue(work);
      final failed = expectLater(first, throwsStateError);
      await gate.started.future;
      final cancelled = queue.action(queue.value.single.id, 'cancel');
      final second = queue.enqueue(work);
      gate.release.complete();
      await Future.wait([failed, cancelled, second]);
      expect(queue.value, hasLength(1));
      expect(queue.value.single.status, 'queued');
      expect(store.load().single.id, queue.value.single.id);
      expect(store.load().single.ref.id, 'frames');
    },
  );

  for (final fail in [false, true]) {
    test(
      'cancel and duplicate during a ${fail ? 'failed' : 'successful'} batch preserve other changes',
      () async {
        final registry = await fixture();
        final store = ControlledDownloadStore(registry.store.preferences);
        final gate = SaveGate(fail: fail);
        store.gates.add(gate);
        final queue = PausedQueue(registry, store);
        addTearDown(queue.dispose);
        queue.value = [
          const SourceDownload(
            id: 'existing',
            ref: AssetRef(WorkRef('sample.two', 'old'), 'old'),
            fileName: 'old.png',
            mimeType: 'image/png',
            status: 'running',
            progress: 0.2,
          ),
        ];
        final work = imageWork('first');
        final first = queue.enqueue(work);
        final settled = fail ? expectLater(first, throwsStateError) : first;
        await gate.started.future;
        final duplicate = queue.enqueue(work);
        final second = queue.enqueue(workFor('gif', 'other'), format: 'gif');
        final cancel = queue.action(queue.value[1].id, 'cancel');
        queue.value = [
          queue.value.first.update(
            status: 'completed',
            progress: 1,
            localUri: 'content://documents/old.png',
          ),
          ...queue.value.skip(1),
        ];
        gate.release.complete();
        await Future.wait([settled, duplicate, second, cancel]);
        expect(queue.value.first.status, 'completed');
        expect(queue.value.first.progress, 1);
        expect(queue.value.first.localUri, 'content://documents/old.png');
        expect(
          queue.value.where((t) => t.ref.work.id == 'first'),
          hasLength(fail ? 0 : 3),
        );
        if (!fail) expect(queue.value[1].status, 'cancelled');
        expect(queue.value.last.format, 'gif');
        expect(
          store.load().map((t) => t.toJson()),
          queue.value.map((t) => t.toJson()),
        );
        expect(store.writes, hasLength(3));
      },
    );
  }

  test('a failed commit does not replay completed social linkages', () async {
    final registry = await fixture();
    await registry.store.save(
      registry.store
          .find('sample.one')
          .copyWith(
            config: {
              'bookmarkAfterDownload': true,
              'followAfterBookmark': true,
            },
          ),
    );
    final store = ControlledDownloadStore(registry.store.preferences);
    final gate = SaveGate(fail: true)..release.complete();
    store.gates.add(gate);
    final queue = PausedQueue(registry, store);
    addTearDown(queue.dispose);
    await expectLater(
      queue.enqueue(workFor('gif', 'social')),
      throwsStateError,
    );
    await queue.retryFailed();
    expect(queue.value, isEmpty);
    expect(registry.calls.where((op) => op == 'favorite'), hasLength(1));
    expect(registry.calls.where((op) => op == 'follow'), hasLength(1));
  });

  for (final reversed in [false, true]) {
    test('real progress and completion pumping cannot start a pending batch'
        "${reversed ? ' with reversed media callbacks' : ''}", () async {
      final sources = (await fixture()).store;
      final registry = reversed
          ? _DelayedDeclaration(sources)
          : ControlledMediaRegistry(sources);
      final store = ControlledDownloadStore(registry.store.preferences);
      store.records = [
        for (var i = 0; i < 3; i++)
          SourceDownload(
            id: 'old-$i',
            ref: AssetRef(WorkRef('sample.one', 'old'), 'old-$i'),
            fileName: 'old-$i.png',
            mimeType: 'image/png',
          ),
      ];
      final queue = SourceDownloadQueue(registry, store);
      addTearDown(queue.dispose);
      Iterable<String> attempts() => registry.attempts.map((a) => a.ref.id);
      MediaAttempt attempt(String id) =>
          registry.attempts.singleWhere((a) => a.ref.id == id);
      SourceDownload task(String id) =>
          queue.value.singleWhere((row) => row.id == id);
      Future<void> waitFor(String phase, bool Function() ready) => untilQueue(
        ready,
        diagnostics: () =>
            'Timed out waiting for $phase. Media ${attempts().toList()}, '
            'tasks ${queue.value.map((row) => "${row.id}=${row.status}").toList()}',
      );

      // Concurrent workers can finish their declarations in either order.
      // Hold the first declaration in one case to exercise that interleaving.
      try {
        await queue.pump();
        if (registry is _DelayedDeclaration) {
          await waitFor(
            'old-1 to start first',
            () => registry.attempts.isNotEmpty,
          );
          expect(attempts(), ['old-1']);
        }
      } finally {
        if (registry is _DelayedDeclaration) registry.release.complete();
      }
      await waitFor('both workers', () => registry.attempts.length >= 2);
      expect(attempts(), unorderedEquals(['old-0', 'old-1']));
      attempt('old-1').progress!(3, 4);
      final gate = SaveGate(fail: true);
      store.gates.add(gate);
      final failed = expectLater(
        queue.enqueue(imageWork('pending')),
        throwsStateError,
      );
      try {
        await waitFor('pending batch save', () => gate.started.isCompleted);
        attempt('old-0').fail();
        await waitFor('old-0 failure', () => task('old-0').status == 'failed');
        expect(task('old-1').progress, 0.75);
        expect(attempts(), unorderedEquals(['old-0', 'old-1']));
      } finally {
        gate.release.complete();
        await failed;
      }
      await waitFor(
        'old-2 after rollback',
        () => registry.attempts.length >= 3,
      );
      expect(attempts().skip(2), ['old-2']);
      expect(queue.value.map((t) => t.ref.work.id), everyElement('old'));
      expect(store.load().map((t) => t.ref.work.id), everyElement('old'));

      await queue.action('old-1', 'cancel');
      attempt('old-1').fail();
      attempt('old-2').fail();
      await waitFor('old-2 failure', () => task('old-2').status == 'failed');
      expect(queue.value.map((t) => (t.id, t.status)), [
        ('old-0', 'failed'),
        ('old-1', 'cancelled'),
        ('old-2', 'failed'),
      ]);

      final previous = registry.attempts.length;
      await queue.retryFailed();
      final retries = registry.attempts.skip(previous);
      await waitFor('both retries', () => retries.length >= 2);
      expect(retries.map((a) => a.ref.id), unorderedEquals(['old-0', 'old-2']));
      for (final retry in retries) {
        retry.fail();
      }
      await waitFor(
        'both retry failures',
        () =>
            task('old-0').status == 'failed' &&
            task('old-2').status == 'failed',
      );
      expect(task('old-1').status, 'cancelled');
      await flushQueue();
    });
  }
}
