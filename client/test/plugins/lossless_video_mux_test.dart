import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/lossless_video_mux.dart';

class RecordingMux implements VideoMuxExecutor {
  List<String>? arguments;
  final execution = PendingMux();
  @override
  Future<VideoMuxExecution> start(List<String> arguments) async {
    this.arguments = arguments;
    return execution;
  }

  Future<void> complete() async {
    while (arguments == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await File(arguments!.last).writeAsBytes([1, 2, 3]);
    execution.done.complete(0);
  }
}

class PendingMux implements VideoMuxExecution {
  final done = Completer<int>();
  int cancellations = 0;
  bool failCancellation = false;
  @override
  Future<int> get exitCode => done.future;
  @override
  Future<void> cancel() async {
    cancellations++;
    if (failCancellation) throw StateError('native cancel failed');
    if (!done.isCompleted) done.complete(255);
  }
}

class DelayedStartMux extends RecordingMux {
  final started = Completer<void>();
  @override
  Future<VideoMuxExecution> start(List<String> arguments) async {
    final execution = await super.start(arguments);
    await started.future;
    return execution;
  }
}

void main() {
  late Directory root;
  late File video;
  late File audio;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('video-mux-test-');
    video = await File('${root.path}/video.m4s').writeAsBytes([1]);
    audio = await File('${root.path}/audio.m4s').writeAsBytes([2]);
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'an unknown native exit retains the owned output and all inputs',
    () async {
      final executor = RecordingMux();
      final job = VideoMuxJob.start(
        staging: root,
        video: video,
        videoCodec: 'avc1.640028',
        isCurrent: () => true,
        executor: executor,
      );
      final failed = expectLater(job.result, throwsStateError);
      while (executor.arguments == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final partial = File(executor.arguments!.last);
      await partial.writeAsBytes([1, 2, 3]);
      executor.execution.done.completeError(
        StateError('lost native exit reply'),
      );
      await failed;
      expect(await partial.exists(), isTrue);
      expect(await video.exists(), isTrue);
    },
  );

  test('merges only local selected tracks with stream copy into MP4', () async {
    final executor = RecordingMux();
    final job = VideoMuxJob.start(
      staging: root,
      video: video,
      audio: audio,
      videoCodec: 'avc1.640028',
      audioCodec: 'mp4a.40.2',
      isCurrent: () => true,
      executor: executor,
    );
    await executor.complete();
    final output = await job.result;
    expect(output.path, endsWith('.mp4'));
    expect(await output.readAsBytes(), [1, 2, 3]);
    final args = executor.arguments!;
    expect(args, containsAllInOrder(['-copyts', '-copytb', '1']));
    expect(args, contains('-xerror'));
    expect(args, containsAllInOrder(['-copyinkf', '-copypriorss', '1']));
    expect(args, containsAllInOrder(['-avoid_negative_ts', 'disabled']));
    expect(args, isNot(contains('-start_at_zero')));
    expect(args.where((a) => a == 'copy'), hasLength(1));
    expect(args, containsAllInOrder(['-map', '0:v:0', '-map', '1:a:0']));
    expect(args, containsAllInOrder(['-protocol_whitelist', 'file']));
    expect(args.where((a) => a.startsWith('file:')), hasLength(2));
    expect(await video.exists(), isTrue);
    expect(await audio.exists(), isTrue);
  });

  test(
    'keeps a lossless FLAC selection and uses MKV without AAC conversion',
    () async {
      final executor = RecordingMux();
      final job = VideoMuxJob.start(
        staging: root,
        video: video,
        audio: audio,
        videoCodec: 'hvc1.2.4.L153.B0',
        audioCodec: 'fLaC',
        isCurrent: () => true,
        executor: executor,
      );
      await executor.complete();
      expect((await job.result).path, endsWith('.mkv'));
      expect(executor.arguments, containsAllInOrder(['-f', 'matroska']));
      expect(executor.arguments, isNot(contains('aac')));
    },
  );

  test('rejects a local track outside this job staging directory', () async {
    final outside = await Directory.systemTemp.createTemp('outside-mux-');
    addTearDown(() => outside.delete(recursive: true));
    final file = await File('${outside.path}/track.m4s').writeAsBytes([1]);
    final executor = RecordingMux();
    final job = VideoMuxJob.start(
      staging: root,
      video: file,
      videoCodec: 'avc1.640028',
      isCurrent: () => true,
      executor: executor,
    );
    await expectLater(
      job.result,
      throwsA(
        isA<VideoMuxException>().having((e) => e.code, 'code', 'invalid_input'),
      ),
    );
    expect(executor.arguments, isNull);
    expect(await file.exists(), isTrue);
  });

  test(
    'revoking an account cancels just the owned native session and cleans its output',
    () async {
      var current = true;
      final executor = RecordingMux();
      final job = VideoMuxJob.start(
        staging: root,
        video: video,
        videoCodec: 'avc1.640028',
        isCurrent: () => current,
        executor: executor,
      );
      final failed = expectLater(
        job.result,
        throwsA(
          isA<VideoMuxException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      while (executor.arguments == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      current = false;
      await failed;
      expect(executor.execution.cancellations, 1);
      expect(
        await Directory(File(executor.arguments!.last).parent.path).exists(),
        isFalse,
      );
      expect(await video.exists(), isTrue);
    },
  );

  test(
    'failed cancellation still waits for native completion before deleting output',
    () async {
      var current = true;
      final executor = RecordingMux()..execution.failCancellation = true;
      final job = VideoMuxJob.start(
        staging: root,
        video: video,
        videoCodec: 'avc1.640028',
        isCurrent: () => current,
        executor: executor,
      );
      Object? failure;
      var completed = false;
      final result = job.result.then<void>(
        (_) => completed = true,
        onError: (Object error) {
          completed = true;
          failure = error;
        },
      );
      while (executor.arguments == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      current = false;
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(completed, isFalse);
      expect(await File(executor.arguments!.last).parent.exists(), isTrue);
      executor.execution.done.complete(255);
      await result;
      expect(failure, isA<VideoMuxException>());
      expect(await File(executor.arguments!.last).parent.exists(), isFalse);
    },
  );

  test(
    'cancel during native creation also waits when cancellation fails',
    () async {
      final executor = DelayedStartMux()..execution.failCancellation = true;
      final job = VideoMuxJob.start(
        staging: root,
        video: video,
        videoCodec: 'avc1.640028',
        isCurrent: () => true,
        executor: executor,
      );
      var completed = false;
      final result = job.result.then<void>(
        (_) => completed = true,
        onError: (Object _) => completed = true,
      );
      while (executor.arguments == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await job.cancel();
      executor.started.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(completed, isFalse);
      expect(await File(executor.arguments!.last).parent.exists(), isTrue);
      executor.execution.done.complete(255);
      await result;
      expect(await File(executor.arguments!.last).parent.exists(), isFalse);
    },
  );
}
