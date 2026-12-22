import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/lossless_video_mux.dart';
import 'package:wowgallery/plugins/video_bounded_output.dart';
import 'package:wowgallery/plugins/video_save_native_coordinator.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';

import 'video_save_selection_test.dart' show catalog;

// This suite intentionally retains an unknown native owner. A separate test
// isolate preserves the coordinator contract without inventing a reset/exit.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'late armed CREATED outcome retains quiet and endpoint without execute or close',
    () async {
      const local = MethodChannel('io.wowgallery.wowgallery/local_storage');
      const native = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
      const events = MethodChannel('flutter.arthenica.com/ffmpeg_kit_event');
      final parent = await (await Directory(
        '.dart_tool/bounded-mux-tests',
      ).create(recursive: true)).createTemp('unknown-');
      final root = await Directory(p.join(parent.path, 'video-save')).create();
      var current = true;
      final workspace = await VideoSaveWorkspace.open(
        root,
        VideoSaveBinding(
          taskId: 'unknown',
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
      final calls = <String>[];
      late Map<String, Object?> receipt;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(native, (call) async {
        calls.add(call.method);
        return call.method == 'ffmpegSession' ? {'sessionId': 91} : null;
      });
      messenger.setMockMethodCallHandler(local, (call) async {
        calls.add(call.method);
        if (call.method == 'getHostProcessIdentity') {
          return {'schema': 1, 'stamp': 'c' * 64};
        }
        if (call.method == 'allocateBoundedVideoOutput') {
          final target = p.join(
            workspace.directory.path,
            'mux-${'d' * 64}',
            'partial.mp4',
          );
          await Directory(p.dirname(target)).create();
          await File(target).writeAsBytes([]);
          receipt = {
            ...Map<String, Object?>.from(call.arguments as Map),
            'handle': 'd' * 64,
            'path': target,
            'sizeBytes': 0,
            'phase': 'allocated',
            'fd': 17,
            'sessionId': null,
            'nativeReturnCode': null,
            'proxyReleased': false,
            'revoked': false,
            'objectChanged': false,
          };
        }
        if (call.method == 'armBoundedVideoOutput') {
          receipt = {...receipt, 'sessionId': 91, 'phase': 'armed'};
          current = false;
        }
        if (call.method == 'revokeBoundedVideoOutput') {
          receipt = {...receipt, 'revoked': true};
        }
        return receipt;
      });
      addTearDown(() async {
        for (final channel in [local, native, events]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
        await workspace.close();
        await parent.delete(recursive: true);
      });
      void guard() {
        if (!current) throw StateError('revoked');
      }

      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: guard,
      );
      final output = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: guard,
      ).result;
      final video = await File(
        p.join(workspace.directory.path, 'video.part'),
      ).writeAsBytes([1]);
      final job = VideoMuxJob.startBounded(
        staging: workspace.directory,
        video: video,
        videoCodec: 'avc1',
        isCurrent: () => current,
        output: output,
      );
      await expectLater(job.result, throwsA(anything));
      expect(job.nativeOutcomeUnknown, isTrue);
      expect(
        calls,
        containsAllInOrder([
          'ffmpegSession',
          'armBoundedVideoOutput',
          'revokeBoundedVideoOutput',
        ]),
      );
      expect(calls, isNot(contains('ffmpegSessionExecute')));
      expect(calls, isNot(contains('closeBoundedVideoOutput')));
      await expectLater(
        job.reconcileBoundedResult(),
        throwsA(isA<VideoMuxException>()),
      );
      expect(await File(receipt['path'] as String).exists(), isTrue);
      var queuedCurrent = true, entered = false;
      final waiting =
          VideoSaveNativeCoordinator.acquire(
            checkCurrent: () {
              if (!queuedCurrent) throw StateError('queued revoked');
            },
          ).then<Object?>((lease) {
            entered = true;
            return lease;
          }, onError: (Object error) => error);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(entered, isFalse);
      queuedCurrent = false;
      expect(
        await waiting.timeout(const Duration(seconds: 3)),
        isA<StateError>(),
      );
      expect(receipt['phase'], 'armed');
      expect(receipt['nativeReturnCode'], isNull);
    },
  );
}
