import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/lossless_video_mux.dart';
import 'package:wowgallery/plugins/video_bounded_output.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';
import 'package:wowgallery/plugins/video_save_native_coordinator.dart';

import 'video_save_selection_test.dart' show catalog;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const local = MethodChannel('io.wowgallery.wowgallery/local_storage');
  const native = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
  const events = MethodChannel('flutter.arthenica.com/ffmpeg_kit_event');
  late Directory parent;
  late VideoSaveWorkspace workspace;
  late VideoBoundedOutputLease output;
  late Map<String, Object?> receipt;
  final order = <String>[];
  List<String>? arguments;
  var current = true;
  int? nativeCode;
  Future<void> Function()? execute;
  Future<void> Function()? beforeArmReply;
  Future<void> Function()? beforeCreatedReply;
  int? reportedSize;
  var release = true;
  var createdId = 71;
  Completer<void>? cancelCompletes;
  setUp(() async {
    current = true;
    nativeCode = null;
    arguments = null;
    order.clear();
    execute = null;
    beforeArmReply = null;
    beforeCreatedReply = null;
    reportedSize = null;
    release = true;
    cancelCompletes = null;
    createdId = 71;
    parent = await (await Directory(
      '.dart_tool/bounded-mux-tests',
    ).create(recursive: true)).createTemp('case-');
    final root = await Directory(p.join(parent.path, 'video-save')).create();
    workspace = await VideoSaveWorkspace.open(
      root,
      VideoSaveBinding(
        taskId: 'mux',
        principalHash: 'a' * 64,
        selection: VideoSaveSelection.fromSelection(
          SourceMediaSelection.choose(
            catalog(),
            videoId: 'video-80',
            audioId: 'audio-high',
          ),
        ),
      ),
      isCurrent: () => current,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(local, (call) async {
      order.add(call.method);
      if (call.method == 'getHostProcessIdentity') {
        return {'schema': 1, 'stamp': 'c' * 64};
      }
      if (call.method == 'allocateBoundedVideoOutput') {
        final request = Map<String, Object?>.from(call.arguments as Map);
        final handle = (request['container'] == 'mkv' ? 'e' : 'd') * 64;
        final target = p.join(
          workspace.directory.path,
          'mux-$handle',
          'partial.${request['container']}',
        );
        await Directory(p.dirname(target)).create();
        await File(target).writeAsBytes([]);
        receipt = {
          ...request,
          'handle': handle,
          'path': target,
          'sizeBytes': 0,
          'phase': 'allocated',
          'revoked': false,
          'objectChanged': false,
          'proxyReleased': false,
          'fd': 17,
          'sessionId': null,
          'nativeReturnCode': null,
        };
      }
      if (call.method == 'armBoundedVideoOutput') {
        receipt = {
          ...receipt,
          'sessionId': (call.arguments as Map)['sessionId'],
          'phase': 'armed',
        };
        await beforeArmReply?.call();
      }
      if (call.method == 'queryBoundedVideoOutput') {
        receipt = {
          ...receipt,
          'nativeReturnCode': nativeCode,
          'sizeBytes':
              reportedSize ?? await File(receipt['path'] as String).length(),
        };
      }
      if (call.method == 'revokeBoundedVideoOutput') {
        receipt = {...receipt, 'revoked': true};
      }
      if (call.method == 'closeBoundedVideoOutput' &&
          (receipt['sessionId'] == null || nativeCode != null)) {
        receipt = {
          ...receipt,
          'phase': release ? 'closed' : 'closing',
          'fd': release ? null : 17,
          'proxyReleased': release,
          'nativeReturnCode': nativeCode,
        };
      }
      return receipt;
    });
    messenger.setMockMethodCallHandler(native, (call) async {
      order.add(call.method);
      if (call.method == 'ffmpegSession') {
        arguments = List<String>.from(
          (call.arguments as Map)['arguments'] as List,
        );
        await beforeCreatedReply?.call();
        return {'sessionId': createdId};
      }
      if (call.method == 'ffmpegSessionExecute') {
        if (execute != null) {
          await execute!();
        } else {
          await File(receipt['path'] as String).writeAsBytes([1, 2, 3]);
          nativeCode = 0;
        }
      }
      if (call.method == 'getReturnCode') return 0;
      if (call.method == 'cancelSession') {
        nativeCode ??= 255;
        if (!(cancelCompletes?.isCompleted ?? true)) {
          cancelCompletes!.complete();
        }
      }
      return null;
    });
    final request = await VideoBoundedOutputRequest.prepare(
      workspace,
      container: 'mp4',
      limitBytes: 128,
      checkCurrent: () {
        if (!current) throw StateError('revoked');
      },
    );
    output = await VideoBoundedOutputAllocation.start(
      request,
      workspace: workspace,
      checkCurrent: () {
        if (!current) throw StateError('revoked');
      },
    ).result;
    await File(
      p.join(workspace.directory.path, 'video.part'),
    ).writeAsBytes([4]);
    await File(
      p.join(workspace.directory.path, 'audio.part'),
    ).writeAsBytes([5]);
    order.clear();
  });
  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in [local, native, events]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    await workspace.close();
    await parent.delete(recursive: true);
  });
  VideoMuxJob start({
    VideoMuxExecutor? executor,
    Directory? staging,
    String codec = 'avc1.640028',
    Iterable<int> mp4TimelineScales = const [],
  }) => VideoMuxJob.startBounded(
    staging: staging ?? workspace.directory,
    video: File(p.join(workspace.directory.path, 'video.part')),
    audio: File(p.join(workspace.directory.path, 'audio.part')),
    videoCodec: codec,
    audioCodec: 'mp4a.40.2',
    isCurrent: () => current,
    output: output,
    mp4TimelineScales: mp4TimelineScales,
    executor: executor,
  );

  test(
    'real adapter creates then arms once before execute and returns original capped partial',
    () async {
      final result = await start(
        mp4TimelineScales: [16384, 48000, 1000],
      ).result;
      expect(result.path, receipt['path']);
      expect(await result.readAsBytes(), [1, 2, 3]);
      expect(
        order,
        containsAllInOrder([
          'ffmpegSession',
          'armBoundedVideoOutput',
          'ffmpegSessionExecute',
          'queryBoundedVideoOutput',
          'closeBoundedVideoOutput',
        ]),
      );
      expect(order.where((m) => m == 'ffmpegSessionExecute'), hasLength(1));
      final args = arguments!;
      expect(args.last, 'fd:');
      expect(
        args,
        containsAllInOrder([
          '-movie_timescale',
          '6144000',
          '-protocol_whitelist',
          'file,fd',
          '-f',
          'mp4',
          '-fd',
          '17',
          'fd:',
        ]),
      );
      expect(args.where((a) => a == '-fd'), hasLength(1));
      expect(args.indexOf('-fd'), greaterThan(args.lastIndexOf('-i')));
      expect(args, isNot(contains('-movflags')));
      expect(args, isNot(contains('-y')));
      expect(args, containsAllInOrder(['-copyts', '-copytb', '1']));
      expect(
        await File(p.join(workspace.directory.path, 'video.part')).exists(),
        isTrue,
      );
      expect(await result.parent.exists(), isTrue);
    },
  );
  test(
    'foreign staging and mismatched container never reach native creation',
    () async {
      for (final create in [
        () => start(staging: workspace.directory.parent),
        () => start(codec: 'unknown-video'),
      ]) {
        await expectLater(create().result, throwsA(isA<VideoMuxException>()));
      }
      expect(arguments, isNull);
      expect(order, isNot(contains('ffmpegSession')));
      expect(await File(receipt['path'] as String).exists(), isTrue);
    },
  );
  test(
    'fake exit zero cannot replace actual bound native completion',
    () async {
      final executor = _FakeExecutor(() async {
        await output.arm(71);
        await File(receipt['path'] as String).writeAsBytes([1, 2, 3]);
        return _FakeExecution(71, Future.value(0));
      });
      final job = start(executor: executor);
      await expectLater(job.result, muxError('native_outcome_unknown'));
      expect(job.nativeOutcomeUnknown, isTrue);
      expect(order, isNot(contains('closeBoundedVideoOutput')));
      expect(await File(receipt['path'] as String).readAsBytes(), [1, 2, 3]);
    },
  );
  test(
    'native failure is closed locally and never deletes tracks or output',
    () async {
      execute = () async {
        await File(receipt['path'] as String).writeAsBytes([1]);
        nativeCode = 1;
      };
      final job = start();
      await expectLater(job.result, muxError('merge_failed'));
      expect(job.nativeOutcomeUnknown, isFalse);
      expect(receipt['phase'], 'closed');
      expect(await job.recoveryDirectory!.exists(), isTrue);
      expect(
        await File(p.join(workspace.directory.path, 'video.part')).exists(),
        isTrue,
      );
    },
  );
  test(
    'cancellation revokes before cancelling only its session then waits for real exit',
    () async {
      final started = Completer<void>();
      cancelCompletes = Completer<void>();
      execute = () async {
        started.complete();
        await cancelCompletes!.future;
      };
      final job = start();
      final failed = expectLater(job.result, muxError('cancelled'));
      await started.future;
      await job.cancel();
      await failed;
      expect(
        order.indexOf('revokeBoundedVideoOutput'),
        lessThan(order.indexOf('cancelSession')),
      );
      expect(order.where((s) => s == 'cancelSession'), hasLength(1));
      expect(order, isNot(contains('cancel')));
      expect(receipt['phase'], 'closed');
      expect(job.nativeOutcomeUnknown, isFalse);
      expect(await job.recoveryDirectory!.exists(), isTrue);
    },
  );
  test(
    'late prearm creation result never executes and releases quiet as unsubmitted',
    () async {
      beforeCreatedReply = () async {
        current = false;
      };
      final job = start();
      await expectLater(job.result, muxError('auth_changed'));
      expect(order, isNot(contains('armBoundedVideoOutput')));
      expect(order, isNot(contains('ffmpegSessionExecute')));
      expect(job.nativeOutcomeUnknown, isFalse);
      expect(receipt['phase'], 'closed');
    },
  );
  test(
    'lost execute reply reconciles the original actual session without another submission',
    () async {
      execute = () async {
        await File(receipt['path'] as String).writeAsBytes([1, 2, 3]);
        nativeCode = 0;
        throw PlatformException(code: 'lost_execute_reply');
      };
      final job = start();
      await expectLater(job.result, throwsA(anything));
      expect(job.nativeOutcomeUnknown, isTrue);
      var entered = false;
      final waiting = VideoSaveNativeCoordinator.acquire(checkCurrent: () {})
          .then((lease) {
            entered = true;
            return lease;
          });
      await Future<void>.delayed(Duration.zero);
      expect(entered, isFalse);
      final file = await job.reconcileBoundedResult();
      (await waiting.timeout(const Duration(seconds: 5))).neverSubmitted();
      expect(file.path, receipt['path']);
      expect(job.nativeOutcomeUnknown, isFalse);
      expect(order.where((s) => s == 'ffmpegSession'), hasLength(1));
      expect(order.where((s) => s == 'ffmpegSessionExecute'), hasLength(1));
    },
  );
  test(
    'reconciliation closes known original execution after logout before rejecting adoption',
    () async {
      execute = () async {
        await File(receipt['path'] as String).writeAsBytes([1, 2, 3]);
        nativeCode = 0;
        throw PlatformException(code: 'lost_execute_reply');
      };
      final job = start();
      await expectLater(job.result, throwsA(anything));
      current = false;
      await expectLater(job.reconcileBoundedResult(), muxError('auth_changed'));
      expect(receipt['phase'], 'closed');
      expect(receipt['proxyReleased'], isTrue);
      expect(job.nativeOutcomeUnknown, isFalse);
    },
  );
  test(
    'known native return does not replace pending proxy settlement',
    () async {
      release = false;
      final job = start();
      await expectLater(job.result, muxError('native_outcome_unknown'));
      expect(job.nativeOutcomeUnknown, isTrue);
      expect(receipt['phase'], 'closing');
      release = true;
      expect((await job.reconcileBoundedResult()).path, receipt['path']);
      expect(job.nativeOutcomeUnknown, isFalse);
    },
  );
  test(
    'quota and actual local extent are checked despite a capped report',
    () async {
      execute = () async {
        await File(receipt['path'] as String).writeAsBytes(List.filled(129, 1));
        nativeCode = 0;
        reportedSize = 128;
      };
      final job = start();
      await expectLater(job.result, muxError('invalid_output'));
      expect(receipt['phase'], 'closed');
      expect(job.nativeOutcomeUnknown, isFalse);
      expect(await File(receipt['path'] as String).length(), 129);
    },
  );
  test('endpoint identity must equal the executor original session', () async {
    final executor = _FakeExecutor(() async {
      await output.arm(72);
      await File(receipt['path'] as String).writeAsBytes([1]);
      nativeCode = 0;
      return _FakeExecution(71, Future.value(0));
    });
    final job = start(executor: executor);
    await expectLater(job.result, muxError('native_outcome_unknown'));
    expect(job.nativeOutcomeUnknown, isTrue);
    expect(receipt['phase'], 'armed');
  });
  test('outside local input cannot enter the fixed bounded command', () async {
    final outside = await File(
      p.join(parent.path, 'outside.part'),
    ).writeAsBytes([1]);
    final job = VideoMuxJob.startBounded(
      staging: workspace.directory,
      video: outside,
      videoCodec: 'avc1',
      isCurrent: () => current,
      output: output,
    );
    await expectLater(job.result, muxError('invalid_input'));
    expect(arguments, isNull);
    expect(await outside.exists(), isTrue);
  });
  test(
    'lossless audio selects matched bounded MKV without faststart or conversion',
    () async {
      final closed = await output.close();
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mkv',
        limitBytes: 128,
        checkCurrent: () {},
        previousClosed: closed,
      );
      output = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: () {},
      ).result;
      final job = VideoMuxJob.startBounded(
        staging: workspace.directory,
        video: File(p.join(workspace.directory.path, 'video.part')),
        audio: File(p.join(workspace.directory.path, 'audio.part')),
        videoCodec: 'hvc1.2.4.L153.B0',
        audioCodec: 'fLaC',
        isCurrent: () => current,
        output: output,
      );
      expect((await job.result).path, endsWith('partial.mkv'));
      expect(arguments, containsAllInOrder(['-c', 'copy']));
      expect(
        arguments!.where((arg) => arg == '-nofind_stream_info'),
        hasLength(1),
      );
      expect(
        arguments!.indexOf('-nofind_stream_info'),
        lessThan(arguments!.indexOf('-i')),
      );
      expect(
        arguments,
        containsAllInOrder(['-f', 'matroska', '-fd', '17', 'fd:']),
      );
      expect(arguments, isNot(contains('aac')));
      expect(arguments, isNot(contains('-movflags')));
    },
  );
  test(
    'cancel acknowledgement never substitutes pending native completion',
    () async {
      final started = Completer<void>(), finish = Completer<void>();
      execute = () async {
        started.complete();
        await finish.future;
        nativeCode = 255;
      };
      final job = start();
      var completed = false;
      final result = job.result.then<Object?>(
        (v) {
          completed = true;
          return v;
        },
        onError: (Object e) {
          completed = true;
          return e;
        },
      );
      await started.future;
      await job.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(completed, isFalse);
      expect(receipt['phase'], 'armed');
      expect(order, isNot(contains('closeBoundedVideoOutput')));
      finish.complete();
      expect(await result, isA<VideoMuxException>());
      expect(receipt['phase'], 'closed');
      expect(await job.recoveryDirectory!.exists(), isTrue);
    },
  );
  test('invalid created session id is known unsubmitted before arm', () async {
    createdId = 0;
    final job = start();
    await expectLater(job.result, muxError('native_session_missing'));
    expect(order, isNot(contains('armBoundedVideoOutput')));
    expect(order, isNot(contains('ffmpegSessionExecute')));
    expect(job.nativeOutcomeUnknown, isFalse);
    final lease = await VideoSaveNativeCoordinator.acquire(
      checkCurrent: () {},
    ).timeout(const Duration(seconds: 2));
    lease.neverSubmitted();
  });
  test(
    'pending execute reply can reconcile known original native exit without re-execute',
    () async {
      final started = Completer<void>(), reply = Completer<void>();
      execute = () async {
        await File(receipt['path'] as String).writeAsBytes([1, 2, 3]);
        nativeCode = 0;
        started.complete();
        await reply.future;
      };
      final job = start();
      var completed = false;
      final original = job.result.then<Object?>(
        (file) {
          completed = true;
          return file;
        },
        onError: (Object e) {
          completed = true;
          return e;
        },
      );
      await started.future;
      try {
        final file = await job.reconcileBoundedResult();
        expect(file.path, receipt['path']);
        expect(completed, isFalse);
        expect(receipt['phase'], 'closed');
        expect(job.nativeOutcomeUnknown, isFalse);
        final quiet = await VideoSaveNativeCoordinator.acquire(
          checkCurrent: () {},
        ).timeout(const Duration(seconds: 2));
        quiet.neverSubmitted();
      } finally {
        reply.complete();
        await original;
      }
      expect(order.where((m) => m == 'ffmpegSessionExecute'), hasLength(1));
    },
  );
  test(
    'closed workspace before arm IPC is provably unsubmitted and releases quiet',
    () async {
      beforeCreatedReply = () async {
        await workspace.close();
      };
      final job = start();
      await expectLater(
        job.result,
        throwsA(isA<VideoSaveWorkspaceException>()),
      );
      expect(order, isNot(contains('armBoundedVideoOutput')));
      expect(order, isNot(contains('ffmpegSessionExecute')));
      expect(receipt['phase'], 'closed');
      expect(job.nativeOutcomeUnknown, isFalse);
      final quiet = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      ).timeout(const Duration(seconds: 2));
      quiet.neverSubmitted();
    },
  );
}

Matcher muxError(String code) =>
    throwsA(isA<VideoMuxException>().having((e) => e.code, 'code', code));

class _FakeExecutor implements VideoMuxExecutor {
  _FakeExecutor(this.create);
  final Future<VideoMuxExecution> Function() create;
  @override
  Future<VideoMuxExecution> start(List<String> _) => create();
}

class _FakeExecution implements VideoBoundedMuxExecution {
  _FakeExecution(this.sessionId, this.exitCode);
  @override
  final int sessionId;
  @override
  final Future<int> exitCode;
  @override
  Future<void> cancel() async {}
}
