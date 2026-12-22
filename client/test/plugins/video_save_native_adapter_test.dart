import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_save_native_inspection.dart';
import 'package:wowgallery/plugins/video_save_native_coordinator.dart';
import 'package:wowgallery/plugins/lossless_video_mux.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
  const events = MethodChannel('flutter.arthenica.com/ffmpeg_kit_event');
  test(
    'a late creation reply never submits an expired native inspection',
    () async {
      final created = Completer<Map<String, Object?>>();
      var executions = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'ffprobeSession') return created.future;
        if (call.method == 'ffprobeSessionExecute') executions++;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(native, null);
        messenger.setMockMethodCallHandler(events, null);
      });
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('native-adapter-');
      addTearDown(() => root.delete(recursive: true));
      final input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
      late VideoSaveNativeInspection job;
      final result = runZoned(
        () {
          job = VideoSaveNativeInspection.start(
            staging: root,
            file: input,
            role: VideoSaveStreamRole.video,
            expectedPackets: 1,
            maxReportBytes: 5120,
            checkCurrent: () {},
          );
          return job.result.then<Object?>(
            (value) => value,
            onError: (Object error) => error,
          );
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) =>
              parent.createTimer(
                zone,
                duration == const Duration(seconds: 30)
                    ? Duration.zero
                    : duration,
                callback,
              ),
        ),
      );
      try {
        await result;
        expect(job.nativeOutcomeUnknown, isFalse);
      } finally {
        created.complete({'sessionId': 71});
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        try {
          await job.close();
        } on VideoSaveNativeException catch (_) {}
      }
      expect(executions, 0);
    },
  );
  test(
    'the real mux adapter waits for the shared native owner before creation',
    () async {
      var creations = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'ffmpegSession') {
          creations++;
          return <String, Object?>{};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('mux-adapter-');
      addTearDown(() => root.delete(recursive: true));
      final input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
      final active = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      );
      final ready = Completer<void>();
      VideoMuxJob? job;
      job = VideoMuxJob.start(
        staging: root,
        video: input,
        videoCodec: 'avc1.42c00a',
        isCurrent: () {
          if (job?.recoveryDirectory != null && !ready.isCompleted) {
            ready.complete();
          }
          return true;
        },
      );
      final outcome = job.result.then<Object?>(
        (value) => value,
        onError: (Object error) => error,
      );
      try {
        await ready.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(Duration.zero);
        expect(creations, 0);
      } finally {
        active.neverSubmitted();
        await outcome;
      }
      expect(job.nativeOutcomeUnknown, isFalse);
    },
  );
  test(
    'revoking a queued owner settles it without releasing the active owner',
    () async {
      final first = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      );
      var current = true;
      final waiting = VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {
          if (!current) throw StateError('revoked owner');
        },
      ).then<Object?>((lease) => lease, onError: (Object error) => error);
      current = false;
      Future<VideoSaveNativeLease>? following;
      try {
        final rejected = await waiting.timeout(
          const Duration(seconds: 2),
          onTimeout: () => null,
        );
        expect(rejected, isA<StateError>());
        var entered = false;
        following = VideoSaveNativeCoordinator.acquire(checkCurrent: () {})
            .then((lease) {
              entered = true;
              return lease;
            });
        await Future<void>.delayed(Duration.zero);
        expect(entered, isFalse);
      } finally {
        first.nativeSettled();
        final result = await waiting;
        if (result is VideoSaveNativeLease) result.neverSubmitted();
        (await following)?.neverSubmitted();
      }
    },
  );
  test(
    'queue waiting does not consume the native session creation deadline',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(
        native,
        (call) async =>
            call.method == 'ffprobeSession' ? <String, Object?>{} : null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(native, null);
        messenger.setMockMethodCallHandler(events, null);
      });
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('native-adapter-');
      addTearDown(() => root.delete(recursive: true));
      final input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
      final active = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      );
      VideoSaveNativeInspection? job;
      final queued = Completer<void>();
      var creationDeadlines = 0;
      late Future<Object?> outcome;
      runZoned(
        () {
          job = VideoSaveNativeInspection.start(
            staging: root,
            file: input,
            role: VideoSaveStreamRole.video,
            expectedPackets: 1,
            maxReportBytes: 5120,
            checkCurrent: () {
              final directory = job?.recoveryDirectory;
              if (directory == null || queued.isCompleted) return;
              final state = File('${directory.path}/state.json');
              if (state.existsSync()) {
                final phase =
                    (jsonDecode(state.readAsStringSync()) as Map)['phase'];
                if (phase == 'starting' || phase == 'waiting_native') {
                  queued.complete();
                }
              }
            },
          );
          outcome = job!.result.then<Object?>(
            (value) => value,
            onError: (Object error) => error,
          );
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (duration == const Duration(seconds: 30)) {
              creationDeadlines++;
              return parent.createTimer(zone, Duration.zero, callback);
            }
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      try {
        await queued.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(Duration.zero);
        expect(creationDeadlines, 0);
        expect(job!.nativeOutcomeUnknown, isFalse);
      } finally {
        active.nativeSettled();
        await outcome;
        try {
          await job!.close();
        } on VideoSaveNativeException catch (_) {}
      }
    },
  );
  test(
    'a missing native session ID is a confirmed unsubmitted inspection',
    () async {
      var executions = 0, creations = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(native, (call) async {
        switch (call.method) {
          case 'getLogLevel':
            return 0;
          case 'getPlatform':
            return 'android';
          case 'getArch':
            return 'arm64-v8a';
          case 'getPackageName':
            return 'min';
          case 'isLTSBuild':
            return false;
          case 'ffprobeSession':
            creations++;
            return <String, Object?>{};
          case 'ffprobeSessionExecute':
            executions++;
            return null;
          default:
            return null;
        }
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(native, null);
        messenger.setMockMethodCallHandler(events, null);
      });
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('native-adapter-');
      addTearDown(() => root.delete(recursive: true));
      final input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
      final job = VideoSaveNativeInspection.start(
        staging: root,
        file: input,
        role: VideoSaveStreamRole.video,
        expectedPackets: 1,
        maxReportBytes: 5120,
        checkCurrent: () {},
      );
      await expectLater(job.result, throwsA(isA<VideoSaveNativeException>()));
      expect(creations, 1);
      expect(executions, 0);
      expect(job.nativeOutcomeUnknown, isFalse);
      await job.close();
      expect(await input.exists(), isTrue);
      final next = await VideoSaveNativeCoordinator.acquire(
        checkCurrent: () {},
      ).timeout(const Duration(seconds: 1));
      next.neverSubmitted();
    },
  );

  test(
    'a missing real mux return code preserves its output and shared lease',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      List<String>? arguments;
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'ffmpegSession') {
          arguments = ((call.arguments as Map)['arguments'] as List)
              .cast<String>();
          return {'sessionId': 72};
        }
        if (call.method == 'ffmpegSessionExecute') {
          await File(arguments!.last).writeAsBytes([1, 2, 3]);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      final root = await Directory(
        '${Directory.current.path}/.dart_tool',
      ).createTemp('mux-adapter-');
      addTearDown(() => root.delete(recursive: true));
      final input = await File('${root.path}/owned.mp4').writeAsBytes([1]);
      final job = VideoMuxJob.start(
        staging: root,
        video: input,
        videoCodec: 'avc1.42c00a',
        isCurrent: () => true,
      );
      await expectLater(
        job.result,
        throwsA(
          isA<VideoMuxException>().having(
            (e) => e.code,
            'code',
            'native_outcome_unknown',
          ),
        ),
      );
      expect(job.nativeOutcomeUnknown, isTrue);
      expect(await File(arguments!.last).exists(), isTrue);
      var current = true, entered = false;
      final queued =
          VideoSaveNativeCoordinator.acquire(
            checkCurrent: () {
              if (!current) throw StateError('cancel queued test');
            },
          ).then<Object?>((lease) {
            entered = true;
            return lease;
          }, onError: (Object error) => error);
      await Future<void>.delayed(Duration.zero);
      expect(entered, isFalse);
      current = false;
      expect(await queued, isA<StateError>());
    },
  );
}
