import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../scripts/dev_execution/resource_queue.dart';
import '../support/process_runner.dart';

void main() {
  late Directory temporary;
  late ResourceQueue queue;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('wowgallery-queue-test-');
    queue = ResourceQueue(temporary);
  });
  tearDown(() => temporary.delete(recursive: true));

  test('two independent computer channels can execute together', () async {
    final a = await queue.acquire({'host:a', 'checkout:a'}, label: 'first');
    final b = await queue.acquire({'host:b', 'checkout:b'}, label: 'second');
    expect((await queue.snapshot()).running, hasLength(2));
    await a.release();
    await b.release();
  });

  test('same checkout waits without blocking an unrelated channel', () async {
    final first = await queue.acquire({
      'host:a',
      'checkout:shared',
    }, label: 'first');
    final waiting = queue.acquire({
      'host:b',
      'checkout:shared',
    }, label: 'waiting');
    await _until(() async => (await queue.snapshot()).queued.length == 1);
    final unrelated = await queue.acquire({
      'host:b',
      'checkout:other',
    }, label: 'other');
    expect((await queue.snapshot()).running, hasLength(2));
    await unrelated.release();
    await first.release();
    final next = await waiting;
    expect(next.waited.inMicroseconds, greaterThan(0));
    await next.release();
  });

  test(
    'all QA identities share the sole Pixel until cleanup completes',
    () async {
      final cleanup = Completer<void>();
      final bodyExited = Completer<void>();
      final first = queue.withResources(
        {'pixel'},
        label: 'QA',
        action: (_) async {
          try {
            bodyExited.complete();
            throw StateError('driver failed');
          } finally {
            await cleanup.future;
          }
        },
      );
      final failure = expectLater(first, throwsStateError);
      await bodyExited.future;
      var entered = false;
      final second = queue.withResources(
        {'pixel'},
        label: 'benchmark',
        action: (_) async => entered = true,
      );
      await _until(() async => (await queue.snapshot()).queued.length == 1);
      expect(entered, isFalse);
      cleanup.complete();
      await failure;
      await second;
      expect(entered, isTrue);
      expect((await queue.snapshot()).running, isEmpty);
    },
  );

  test(
    'cancelled queued work never acquires a resource or starts its body',
    () async {
      final first = await queue.acquire({'pixel'}, label: 'first');
      var cancelled = false;
      var entered = false;
      final waiting = queue.withResources(
        {'pixel'},
        label: 'cancelled',
        cancelled: () => cancelled,
        action: (_) async => entered = true,
      );
      final check = expectLater(waiting, throwsA(isA<QueueCancelled>()));
      await _until(() async => (await queue.snapshot()).queued.length == 1);
      cancelled = true;
      await check;
      expect(entered, isFalse);
      await first.release();
    },
  );

  test(
    'pause cancels the queue but lets the current owner finish safely',
    () async {
      final current = await queue.acquire({'pixel'}, label: 'current');
      final waiting = queue.acquire({'pixel'}, label: 'waiting');
      final check = expectLater(waiting, throwsA(isA<QueueCancelled>()));
      await _until(() async => (await queue.snapshot()).queued.length == 1);
      await queue.pause();
      await check;
      await expectLater(
        queue.acquire({'host:a'}, label: 'new'),
        throwsA(isA<QueuePaused>()),
      );
      expect((await queue.snapshot()).running, hasLength(1));
      await current.release();
      await queue.resume();
      final resumed = await queue.acquire({'host:a'}, label: 'resumed');
      await resumed.release();
    },
  );

  test('a queued cancellation decision is observed once per poll', () async {
    final current = await queue.acquire({'pixel'}, label: 'current');
    var checks = 0;
    try {
      await expectLater(
        queue.acquire(
          {'pixel'},
          label: 'cancel-on-second-observation',
          cancelled: () => ++checks == 2,
          waitTimeout: const Duration(seconds: 2),
        ),
        throwsA(isA<QueueCancelled>()),
      );
      expect(checks, 2);
      expect((await queue.snapshot()).running.single.label, 'current');
    } finally {
      await current.release();
    }
  });

  test(
    'two queue objects coordinate through the same persistent state',
    () async {
      final other = ResourceQueue(temporary);
      final current = await queue.acquire({'pixel'}, label: 'current');
      await expectLater(
        other.acquire(
          {'pixel'},
          label: 'other',
          waitTimeout: const Duration(milliseconds: 120),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect((await other.snapshot()).running.single.label, 'current');
      await current.release();
    },
  );

  test(
    'corrupt queue state fails closed instead of forgetting owners',
    () async {
      await File('${temporary.path}/state.json').writeAsString('{broken');
      await expectLater(
        queue.acquire({'pixel'}, label: 'unsafe'),
        throwsA(isA<FormatException>()),
      );
    },
  );
  test(
    'a missing initialized state cannot silently forget an active owner',
    () async {
      await queue.acquire({'pixel'}, label: 'active');
      await File('${temporary.path}/state.json').delete();
      await expectLater(
        queue.acquire({'pixel'}, label: 'new'),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('different processes serialize the same Pixel resource', () async {
    final children = <Process>[];
    final drains = <Future<void>>[];
    Future<void> start(String name) async {
      final process = await Process.start(testDartExecutable(), [
        File('test/support/resource_queue_probe.dart').absolute.path,
        temporary.path,
        'pixel',
        name,
      ]);
      children.add(process);
      drains.add(
        Future.wait([
          process.stdout.drain<void>(),
          process.stderr.drain<void>(),
        ]).then((_) {}),
      );
    }

    try {
      await start('first');
      await _until(() => File('${temporary.path}/first.granted').exists());
      await start('second');
      await _until(() async => (await queue.snapshot()).queued.length == 1);
      expect(await File('${temporary.path}/second.granted').exists(), isFalse);
      await File('${temporary.path}/first.release').writeAsString('release');
      await _until(() => File('${temporary.path}/second.granted').exists());
      await File('${temporary.path}/second.release').writeAsString('release');
      expect(await Future.wait(children.map((child) => child.exitCode)), [
        0,
        0,
      ]);
    } finally {
      for (final child in children) {
        child.kill();
      }
      await Future.wait(children.map((child) => child.exitCode));
      await Future.wait(drains);
    }
  });

  test(
    'an abruptly stopped owner is not stolen while children could remain',
    () async {
      final process = await Process.start(testDartExecutable(), [
        File('test/support/resource_queue_probe.dart').absolute.path,
        temporary.path,
        'pixel',
        'interrupted',
      ]);
      final drain = Future.wait([
        process.stdout.drain<void>(),
        process.stderr.drain<void>(),
      ]);
      try {
        await _until(
          () => File('${temporary.path}/interrupted.granted').exists(),
        );
        process.kill();
        await process.exitCode;
        await expectLater(
          queue.acquire(
            {'pixel'},
            label: 'unsafe-retry',
            waitTimeout: const Duration(milliseconds: 120),
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect((await queue.snapshot()).running.single.label, 'interrupted');
      } finally {
        process.kill();
        await process.exitCode;
        await drain;
      }
    },
  );

  test('disappearing queue state cannot silently reissue the device', () async {
    final lease = await queue.acquire({'pixel'}, label: 'original');
    await File('${temporary.path}/state.json').delete();
    await expectLater(lease.requireActive(), throwsStateError);
    await expectLater(
      queue.acquire({'pixel'}, label: 'replacement'),
      throwsFormatException,
    );
  });

  test('two repositories use the same two host lanes and one device', () async {
    final first = await Directory('${temporary.path}/host').create();
    final second = await Directory('${temporary.path}/plugins').create();
    for (final dir in [first, second]) {
      expect((await Process.run('git', ['init', dir.path])).exitCode, 0);
      await expectLater(ResourceQueue.forRepository(dir), throwsStateError);
      await _shareQueue(dir, first);
    }
    final host = await ResourceQueue.forRepository(first);
    final plugins = await ResourceQueue.forRepository(second);
    final a = await host.acquire({'host:a', 'pixel'}, label: 'host');
    final b = await plugins.acquire({'host:b'}, label: 'plugins');
    try {
      await a.requireActive();
      expect((await plugins.snapshot()).running, hasLength(2));
      for (final resource in ['pixel', 'host:a', 'host:b']) {
        await expectLater(
          plugins.acquire(
            {resource},
            label: 'conflict',
            waitTimeout: const Duration(milliseconds: 120),
          ),
          throwsA(isA<TimeoutException>()),
        );
      }
      await host.pause();
      await expectLater(
        plugins.acquire({'other'}, label: 'paused'),
        throwsA(isA<QueuePaused>()),
      );
    } finally {
      await b.release();
      await a.release();
    }
    await expectLater(a.requireActive(), throwsStateError);
  });

  test(
    'shared QA API lease is exclusive across QA and benchmark identities',
    () async {
      final init = await Process.run('git', ['init', temporary.path]);
      expect(init.exitCode, 0);
      await _shareQueue(temporary, temporary);
      final commonQueue = await ResourceQueue.forRepository(temporary);
      final finishCleanup = Completer<void>();
      final firstEntered = Completer<void>();
      final first = withPixelLease(
        checkout: temporary,
        serial: 'pixel',
        action: (_) async {
          firstEntered.complete();
          await finishCleanup.future;
        },
      );
      await firstEntered.future;
      var benchmarkEntered = false;
      final second = withPixelLease(
        checkout: temporary,
        serial: 'pixel',
        action: (_) async => benchmarkEntered = true,
      );
      await _until(
        () async => (await commonQueue.snapshot()).queued.length == 1,
      );
      expect(benchmarkEntered, isFalse);
      finishCleanup.complete();
      await first;
      await second;
      expect(benchmarkEntered, isTrue);
    },
  );
}

Future<void> _until(Future<bool> Function() condition) async {
  final deadline = Stopwatch()..start();
  while (!await condition()) {
    if (deadline.elapsed > const Duration(seconds: 5)) {
      throw TimeoutException('Queue did not reach the observable state');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _shareQueue(Directory checkout, Directory anchor) async {
  expect(
    (await Process.run('git', [
      'config',
      '--local',
      'wowgallery.queueRepository',
      anchor.absolute.path,
    ], workingDirectory: checkout.path)).exitCode,
    0,
  );
}
