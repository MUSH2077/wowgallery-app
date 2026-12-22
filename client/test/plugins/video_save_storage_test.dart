import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_staging_budget.dart';
import 'package:wowgallery/plugins/video_save_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  test(
    'video staging accounts paused files and all outstanding reservations',
    () async {
      final root = await Directory.systemTemp.createTemp('video-budget-');
      addTearDown(() => root.delete(recursive: true));
      await File('${root.path}/paused.part').writeAsBytes(List.filled(30, 0));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'availableBytes': 1000, 'totalBytes': 2000},
          );
      final budget = await VideoSaveStagingBudget.open(
        root,
        maxBytes: 100,
        minFreeBytes: 10,
      );
      addTearDown(budget.close);
      final first = await budget.reserve(40, checkCurrent: () {});
      addTearDown(first.release);
      await expectLater(
        budget.reserve(31, checkCurrent: () {}),
        throwsA(
          isA<VideoSaveStorageException>().having(
            (e) => e.code,
            'code',
            'quota',
          ),
        ),
      );
      final second = await budget.reserve(30, checkCurrent: () {});
      await second.release();
      expect(await File('${root.path}/paused.part').length(), 30);
    },
  );
  test(
    'committed staging bytes consume a reservation without being counted twice',
    () async {
      final root = await Directory.systemTemp.createTemp('video-budget-');
      addTearDown(() => root.delete(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'availableBytes': 1000, 'totalBytes': 2000},
          );
      final budget = await VideoSaveStagingBudget.open(
        root,
        maxBytes: 100,
        minFreeBytes: 10,
      );
      addTearDown(budget.close);
      final lease = await budget.reserve(70, checkCurrent: () {});
      addTearDown(lease.release);
      await lease.write(70, () async {
        await File('${root.path}/video.part').writeAsBytes(List.filled(70, 0));
      });
      final next = await budget.reserve(30, checkCurrent: () {});
      await next.release();
      expect(await File('${root.path}/video.part').length(), 70);
    },
  );
  Future<(Directory, VideoSaveStagingBudget)> openBudget({
    int max = 100,
    int available = 1000,
    int margin = 10,
  }) async {
    final root = await Directory.systemTemp.createTemp('video-budget-');
    addTearDown(() => root.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => {'availableBytes': available, 'totalBytes': 2000},
        );
    final budget = await VideoSaveStagingBudget.open(
      root,
      maxBytes: max,
      minFreeBytes: margin,
    );
    addTearDown(budget.close);
    return (root, budget);
  }

  test(
    'bounded reservation caps retained bytes and outstanding allocations without rejecting a smaller save',
    () async {
      final (root, budget) = await openBudget();
      await File('${root.path}/paused.part').writeAsBytes(List.filled(30, 0));
      final earlier = await budget.reserve(20, checkCurrent: () {});
      addTearDown(earlier.release);
      final lease = await budget.reserveUpTo(
        80,
        minimumBytes: 40,
        checkCurrent: () {},
      );
      addTearDown(lease.release);
      expect(lease.bytes, 50);
      await expectLater(
        budget.reserve(1, checkCurrent: () {}),
        storageError('quota'),
      );
      await lease.write(10, () async {
        await File('${root.path}/new.part').writeAsBytes(List.filled(10, 0));
      });
      expect(lease.bytes, 50);
      expect(await File('${root.path}/paused.part').length(), 30);
    },
  );

  test(
    'bounded reservation observes storage once and keeps the physical free-space margin',
    () async {
      final (_, budget) = await openBudget(available: 80);
      final earlier = await budget.reserve(20, checkCurrent: () {});
      addTearDown(earlier.release);
      var observations = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            observations++;
            return {'availableBytes': 80, 'totalBytes': 2000};
          });
      final lease = await budget.reserveUpTo(
        100,
        minimumBytes: 50,
        checkCurrent: () {},
      );
      addTearDown(lease.release);
      expect(observations, 1);
      expect(lease.bytes, 50);
      await expectLater(
        budget.reserveUpTo(100, minimumBytes: 1, checkCurrent: () {}),
        storageError('space'),
      );
    },
  );
  test(
    'bounded reservation honors the requested maximum when space is abundant',
    () async {
      final (_, budget) = await openBudget();
      final lease = await budget.reserveUpTo(
        23,
        minimumBytes: 1,
        checkCurrent: () {},
      );
      addTearDown(lease.release);
      expect(lease.bytes, 23);
      await expectLater(lease.write(24, () async {}), storageError('limit'));
    },
  );
  test(
    'bounded reservation can request above the quota without expanding it',
    () async {
      final (_, budget) = await openBudget();
      await expectLater(
        budget.reserve(101, checkCurrent: () {}),
        storageError('limit'),
      );
      final lease = await budget.reserveUpTo(
        1000,
        minimumBytes: 100,
        checkCurrent: () {},
      );
      addTearDown(lease.release);
      expect(lease.bytes, 100);
      await expectLater(
        budget.reserve(1, checkCurrent: () {}),
        storageError('quota'),
      );
    },
  );
  for (final (requested, minimum) in [
    (0, 1),
    (-1, 1),
    (10, 0),
    (10, -1),
    (10, 11),
    (9007199254740992, 1),
  ]) {
    test(
      'bounded reservation rejects invalid limits before native capacity ($requested, $minimum)',
      () async {
        final (_, budget) = await openBudget();
        var observations = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async {
              observations++;
              return {'availableBytes': 1000, 'totalBytes': 2000};
            });
        await expectLater(
          budget.reserveUpTo(
            requested,
            minimumBytes: minimum,
            checkCurrent: () {},
          ),
          storageError('limit'),
        );
        expect(observations, 0);
        await budget.close();
      },
    );
  }
  test(
    'bounded reservation distinguishes quota below the minimum from physical space',
    () async {
      final (root, budget) = await openBudget(available: 0);
      await File('${root.path}/paused.part').writeAsBytes(List.filled(81, 0));
      await expectLater(
        budget.reserveUpTo(100, minimumBytes: 20, checkCurrent: () {}),
        storageError('quota'),
      );
      await expectLater(
        budget.reserveUpTo(100, minimumBytes: 19, checkCurrent: () {}),
        storageError('space'),
      );
      await budget.close();
      expect(await File('${root.path}/paused.part').length(), 81);
    },
  );
  test(
    'bounded reservations serialize their observed caps without overbooking',
    () async {
      final (_, budget) = await openBudget();
      final first = budget.reserveUpTo(
        70,
        minimumBytes: 20,
        checkCurrent: () {},
      );
      final second = budget.reserveUpTo(
        70,
        minimumBytes: 20,
        checkCurrent: () {},
      );
      final leases = await Future.wait([first, second]);
      for (final lease in leases) {
        addTearDown(lease.release);
      }
      expect(leases.map((lease) => lease.bytes).toList(), [70, 30]);
      await expectLater(
        budget.reserveUpTo(1, minimumBytes: 1, checkCurrent: () {}),
        storageError('quota'),
      );
    },
  );
  test(
    'bounded reservation rejects a late capacity reply after source revocation without allocating',
    () async {
      final (_, budget) = await openBudget();
      var current = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            current = false;
            return {'availableBytes': 1000, 'totalBytes': 2000};
          });
      await expectLater(
        budget.reserveUpTo(
          100,
          minimumBytes: 1,
          checkCurrent: () {
            if (!current) throw StateError('revoked');
          },
        ),
        throwsStateError,
      );
      await budget.close();
    },
  );
  test(
    'bounded reservation rechecks disk space and retained-file quota before any write',
    () async {
      final (root, budget) = await openBudget();
      final lease = await budget.reserveUpTo(
        80,
        minimumBytes: 1,
        checkCurrent: () {},
      );
      addTearDown(lease.release);
      var writes = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'availableBytes': 89, 'totalBytes': 2000},
          );
      await expectLater(
        lease.write(1, () async {
          writes++;
        }),
        storageError('space'),
      );
      await File('${root.path}/retained.part').writeAsBytes(List.filled(21, 0));
      await expectLater(
        lease.write(1, () async {
          writes++;
        }),
        storageError('quota'),
      );
      expect(writes, 0);
      expect(lease.bytes, 80);
    },
  );
  test(
    'bounded reservation keeps staging-directory restrictions and the original cap after release',
    () async {
      final (root, budget) = await openBudget();
      final outside = await Directory.systemTemp.createTemp(
        'video-budget-outside-',
      );
      addTearDown(() => outside.delete(recursive: true));
      await expectLater(
        budget.reserveUpTo(
          100,
          minimumBytes: 1,
          checkCurrent: () {},
          stagingDirectory: outside,
        ),
        storageError('invalid_directory'),
      );
      final staging = await Directory('${root.path}/owned').create();
      final lease = await budget.reserveUpTo(
        27,
        minimumBytes: 1,
        checkCurrent: () {},
        stagingDirectory: staging,
      );
      expect(lease.bytes, 27);
      await lease.release();
      expect(lease.bytes, 27);
      await expectLater(lease.write(1, () async {}), storageError('released'));
    },
  );

  test(
    'video reservations are serialized and cannot overbook one directory',
    () async {
      final (_, budget) = await openBudget();
      final first = budget.reserve(60, checkCurrent: () {});
      final other = budget.reserve(60, checkCurrent: () {});
      final checkOther = expectLater(other, storageError('quota'));
      final lease = await first;
      addTearDown(lease.release);
      await checkOther;
    },
  );

  test(
    'every staging write rechecks physical capacity before its writer',
    () async {
      final (_, budget) = await openBudget();
      final lease = await budget.reserve(60, checkCurrent: () {});
      addTearDown(lease.release);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {'availableBytes': 69, 'totalBytes': 2000},
          );
      var writes = 0;
      await expectLater(
        lease.write(1, () async {
          writes++;
        }),
        storageError('space'),
      );
      expect(writes, 0);
    },
  );

  test(
    'a revoked reservation cannot run its writer or leave a phantom allocation',
    () async {
      final (_, budget) = await openBudget();
      var current = true;
      void check() {
        if (!current) throw StateError('revoked');
      }

      final lease = await budget.reserve(60, checkCurrent: check);
      addTearDown(lease.release);
      current = false;
      var writes = 0;
      await expectLater(
        lease.write(1, () async {
          writes++;
        }),
        throwsStateError,
      );
      expect(writes, 0);
      await lease.release();
      final next = await budget.reserve(100, checkCurrent: () {});
      await next.release();
    },
  );

  test(
    'revocation while native capacity is pending refuses the reservation',
    () async {
      final (_, budget) = await openBudget();
      final entered = Completer<void>(), reply = Completer<Map<String, int>>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            entered.complete();
            return reply.future;
          });
      var current = true;
      final request = budget.reserve(
        60,
        checkCurrent: () {
          if (!current) throw StateError('revoked');
        },
      );
      final rejected = expectLater(request, throwsStateError);
      await entered.future;
      current = false;
      reply.complete({'availableBytes': 1000, 'totalBytes': 2000});
      await rejected;
      // close succeeds only if the failed request retained no reservation.
      await budget.close();
    },
  );

  test(
    'a partial writer failure retains bytes and allocation until release',
    () async {
      final (root, budget) = await openBudget(max: 25);
      final lease = await budget.reserve(20, checkCurrent: () {});
      addTearDown(lease.release);
      final partial = File('${root.path}/video.part');
      await expectLater(
        lease.write(20, () async {
          await partial.writeAsBytes([1, 2], flush: true);
          throw StateError('interrupted');
        }),
        throwsStateError,
      );
      await expectLater(
        budget.reserve(4, checkCurrent: () {}),
        storageError('quota'),
      );
      await lease.release();
      final resumed = await budget.reserve(23, checkCurrent: () {});
      await resumed.release();
      expect(await partial.readAsBytes(), [1, 2]);
    },
  );

  test('release is idempotent and never permits another write', () async {
    final (_, budget) = await openBudget();
    final lease = await budget.reserve(20, checkCurrent: () {});
    await lease.release();
    await lease.release();
    await expectLater(lease.write(1, () async {}), storageError('released'));
    await budget.close();
    await expectLater(
      budget.reserve(1, checkCurrent: () {}),
      storageError('closed'),
    );
  });

  test(
    'a second budget cannot bypass reservations for the same root',
    () async {
      final (root, budget) = await openBudget();
      await expectLater(
        VideoSaveStagingBudget.open(root, maxBytes: 100, minFreeBytes: 10),
        storageError('in_use'),
      );
      final lease = await budget.reserve(20, checkCurrent: () {});
      await expectLater(budget.close(), storageError('in_use'));
      await lease.release();
    },
  );

  test(
    'invalid writes do not enter the writer or consume an allocation',
    () async {
      final (_, budget) = await openBudget();
      final lease = await budget.reserve(20, checkCurrent: () {});
      addTearDown(lease.release);
      var writes = 0;
      for (final bytes in [0, -1, 21, 9007199254740992]) {
        await expectLater(
          lease.write(bytes, () async {
            writes++;
          }),
          storageError('limit'),
        );
      }
      expect(writes, 0);
    },
  );

  test(
    'staging traversal is bounded and never removes retained files',
    () async {
      final (root, budget) = await openBudget();
      final deep = Directory(
        '${root.path}/${List.filled(9, 'nested').join('/')}',
      );
      await deep.create(recursive: true);
      await expectLater(
        budget.reserve(1, checkCurrent: () {}),
        storageError('limit'),
      );
      expect(await deep.exists(), isTrue);
    },
  );

  for (final (max, margin) in [
    (0, 0),
    (-1, 0),
    (100, -1),
    (9007199254740992, 0),
    (100, 9007199254740992),
  ]) {
    test('invalid video budget limits are rejected ($max, $margin)', () async {
      final root = await Directory.systemTemp.createTemp('video-budget-');
      addTearDown(() => root.delete(recursive: true));
      await expectLater(
        VideoSaveStagingBudget.open(root, maxBytes: max, minFreeBytes: margin),
        storageError('limit'),
      );
    });
  }

  for (final (index, response) in <Object?>[
    null,
    false,
    '',
    [],
    {},
    {'availableBytes': 0, 'totalBytes': 0},
    {'availableBytes': -1, 'totalBytes': 100},
    {'availableBytes': 101, 'totalBytes': 100},
    {'availableBytes': 1.0, 'totalBytes': 100},
    {'availableBytes': 1, 'totalBytes': 100.0},
    {'availableBytes': true, 'totalBytes': 100},
    {'availableBytes': 1, 'totalBytes': 9007199254740992},
    {'availableBytes': 1, 'totalBytes': 100, 'path': 'private-path'},
  ].indexed) {
    test('unknown storage response fails closed (case $index)', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => response);
      await expectLater(
        VideoSaveStorage.query(),
        throwsA(
          isA<VideoSaveStorageException>().having(
            (e) => e.code,
            'code',
            'protocol',
          ),
        ),
      );
    });
  }
  test('a full staging volume is reported as zero available bytes', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (_) async => {'availableBytes': 0, 'totalBytes': 100},
        );
    final state = await VideoSaveStorage.query();
    expect(state.availableBytes, 0);
    expect(state.totalBytes, 100);
  });
  test(
    'missing native storage support cannot manufacture available space',
    () async {
      await expectLater(
        VideoSaveStorage.query(),
        throwsA(
          isA<VideoSaveStorageException>().having(
            (e) => e.code,
            'code',
            'unsupported',
          ),
        ),
      );
    },
  );
  test(
    'native failure remains unavailable without leaking its message',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => throw PlatformException(
              code: 'storage_unavailable',
              message: 'private-native-context',
            ),
          );
      await expectLater(
        VideoSaveStorage.query(),
        throwsA(
          isA<VideoSaveStorageException>()
              .having((e) => e.code, 'code', 'unavailable')
              .having(
                (e) => e.toString(),
                'public message',
                isNot(contains('private-native-context')),
              ),
        ),
      );
    },
  );

  test(
    'video staging reads app-volume available bytes without accepting a path',
    () async {
      MethodCall? request;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            request = call;
            return {'availableBytes': 8589934592, 'totalBytes': 137438953472};
          });
      final state = await VideoSaveStorage.query();
      expect(request!.method, 'videoSaveStorage');
      expect(request!.arguments, isNull);
      expect(state.availableBytes, 8589934592);
      expect(state.totalBytes, 137438953472);
    },
  );
}

Matcher storageError(String code) => throwsA(
  isA<VideoSaveStorageException>().having((error) => error.code, 'code', code),
);
