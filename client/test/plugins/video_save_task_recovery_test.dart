import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_bounded_output.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_task_state.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';
import 'package:wowgallery/plugins/video_publication.dart';

import 'video_save_selection_test.dart' show catalog;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  var actual = 'c' * 64;
  final calls = <String>[];
  Future<void> Function()? beforeIdentityReply;
  setUp(() {
    actual = 'c' * 64;
    calls.clear();
    beforeIdentityReply = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          await beforeIdentityReply?.call();
          return {'schema': 1, 'stamp': actual};
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test(
    'real different process retires original request into immutable history before returning staging bookkeeping',
    () async {
      final binding = VideoSaveBinding(
        taskId: 'recovery',
        principalHash: 'a' * 64,
        selection: VideoSaveSelection.fromSelection(
          SourceMediaSelection.choose(
            catalog(),
            videoId: 'video-80',
            audioId: 'audio-high',
          ),
        ),
      );
      final request = VideoBoundedOutputRequest.fromPrivateJson({
        'schema': 1,
        'executionId': binding.executionId,
        'bindingSha256': binding.digest,
        'processStamp': 'b' * 64,
        'attemptId': 'd' * 64,
        'container': binding.selection.container,
        'limitBytes': 4096,
        'previousClosedHandle': null,
      });
      final original = VideoSaveTaskState.begin(
        binding,
        nativeProcessStamp: 'b' * 64,
      ).withNativeOutput(request).withPhase(VideoSaveTaskPhase.nativeUnknown);
      final before = jsonEncode(original.toPrivateJson());
      var checks = 0;
      final retired = await original.retirePreviousNativeProcess(
        checkCurrent: () {
          checks++;
        },
      );
      expect(calls, ['getHostProcessIdentity']);
      expect(checks, greaterThanOrEqualTo(2));
      expect(retired.binding, same(binding));
      expect(retired.nativeProcessStamp, 'c' * 64);
      expect(retired.phase, VideoSaveTaskPhase.staging);
      expect(retired.nativeOutput, isNull);
      expect(retired.publication, isNull);
      expect(retired.retiredNativeAttempts, hasLength(1));
      final history = retired.retiredNativeAttempts.single;
      expect(history.nativeProcessStamp, 'b' * 64);
      expect(history.retiredByProcessStamp, 'c' * 64);
      expect(history.phase, VideoSaveTaskPhase.nativeUnknown);
      expect(history.nativeOutput!.toPrivateJson(), request.toPrivateJson());
      expect(jsonEncode(original.toPrivateJson()), before);
      expect(
        () => retired.retiredNativeAttempts.clear(),
        throwsUnsupportedError,
      );
      final restored = VideoSaveTaskState.fromPrivateJson(
        jsonDecode(jsonEncode(retired.toPrivateJson())) as Map<String, dynamic>,
      );
      expect(restored.toPrivateJson(), retired.toPrivateJson());
      expect(retired.toPrivateJson()['schema'], 3);
    },
  );
  test(
    'rewriting only old output process cannot replay retired attempt nonce',
    () async {
      final original = recoveryTask();
      final retired = await original.retirePreviousNativeProcess(
        checkCurrent: () {},
      );
      final replay = VideoBoundedOutputRequest.fromPrivateJson({
        ...original.nativeOutput!.toPrivateJson(),
        'processStamp': actual,
      });
      expect(() => retired.withNativeOutput(replay), throwsFormatException);
      final raw = {
        ...retired.toPrivateJson(),
        'nativeOutput': replay.toPrivateJson(),
      };
      expect(
        () => VideoSaveTaskState.fromPrivateJson(raw),
        throwsFormatException,
      );
    },
  );
  test(
    'same native process cannot retire an unknown engine or isolate restart',
    () async {
      final original = recoveryTask();
      final before = jsonEncode(original.toPrivateJson());
      actual = original.nativeProcessStamp;
      await expectLater(
        original.retirePreviousNativeProcess(checkCurrent: () {}),
        recoveryError('native_process_unchanged'),
      );
      expect(original.retiredNativeAttempts, isEmpty);
      expect(original.nativeOutput, isNotNull);
      expect(jsonEncode(original.toPrivateJson()), before);
      expect(calls, ['getHostProcessIdentity']);
    },
  );
  test(
    'late task ownership change rejects identity result without changing original',
    () async {
      final original = recoveryTask();
      final before = jsonEncode(original.toPrivateJson());
      var current = true;
      final reply = Completer<void>();
      beforeIdentityReply = () => reply.future;
      final pending = original.retirePreviousNativeProcess(
        checkCurrent: () {
          if (!current) throw StateError('old task');
        },
      );
      final rejected = expectLater(pending, throwsStateError);
      current = false;
      reply.complete();
      await rejected;
      expect(original.retiredNativeAttempts, isEmpty);
      expect(original.nativeProcessStamp, 'b' * 64);
      expect(jsonEncode(original.toPrivateJson()), before);
    },
  );
  for (final phase in [
    VideoSaveTaskPhase.cancelled,
    VideoSaveTaskPhase.cancelling,
  ]) {
    test(
      'retirement preserves ${phase.name} intent without reading a new process',
      () async {
        final original = recoveryTask().withPhase(phase);
        await expectLater(
          original.retirePreviousNativeProcess(checkCurrent: () {}),
          recoveryError('not_resumable'),
        );
        expect(calls, isEmpty);
        expect(original.phase, phase);
      },
    );
  }
  for (final phase in [
    VideoSaveTaskPhase.publishing,
    VideoSaveTaskPhase.publicationUnknown,
    VideoSaveTaskPhase.acknowledged,
  ]) {
    test(
      'publication ${phase.name} keeps exact original request without minting current identity',
      () async {
        final base = recoveryTask();
        final request = VideoPublicationRequest(
          identity: VideoPublicationIdentity(
            executionId: base.binding.executionId,
            bindingSha256: base.binding.digest,
          ),
          path: '/private/video-save/owned/mux/complete.mp4',
          displayName: 'saved.mp4',
          mimeType: base.binding.selection.mimeType,
          expectedBytes: 42,
          sha256: 'e' * 64,
        );
        final original = base.withPublication(request).withPhase(phase);
        final before = jsonEncode(original.toPrivateJson());
        await expectLater(
          original.retirePreviousNativeProcess(checkCurrent: () {}),
          recoveryError('publication_retained'),
        );
        expect(calls, isEmpty);
        expect(jsonEncode(original.toPrivateJson()), before);
        expect(original.publication!.toPrivateJson(), request.toPrivateJson());
      },
    );
  }
  test(
    'new active request and phase retain prior process history and reject retired stamp',
    () async {
      final original = recoveryTask();
      final retired = await original.retirePreviousNativeProcess(
        checkCurrent: () {},
      );
      expect(
        () => retired.withNativeOutput(original.nativeOutput!),
        throwsFormatException,
      );
      final fresh = VideoBoundedOutputRequest.fromPrivateJson({
        ...original.nativeOutput!.toPrivateJson(),
        'processStamp': actual,
        'attemptId': 'e' * 64,
      });
      final merging = retired
          .withNativeOutput(fresh)
          .withPhase(VideoSaveTaskPhase.verifying);
      expect(
        merging.retiredNativeAttempts.single.nativeOutput!.attemptId,
        'd' * 64,
      );
      expect(merging.nativeOutput!.attemptId, 'e' * 64);
      expect(
        VideoSaveTaskState.fromPrivateJson(
          merging.toPrivateJson(),
        ).toPrivateJson(),
        merging.toPrivateJson(),
      );
    },
  );
  test(
    'retirement history cap refuses rather than dropping earlier private evidence',
    () async {
      var task = recoveryTask();
      for (var i = 1; i <= VideoSaveTaskState.maxRetiredNativeAttempts; i++) {
        actual = i.toRadixString(16).padLeft(64, '0');
        task = await task.retirePreviousNativeProcess(checkCurrent: () {});
      }
      final before = jsonEncode(task.toPrivateJson());
      calls.clear();
      actual = 'f' * 64;
      await expectLater(
        task.retirePreviousNativeProcess(checkCurrent: () {}),
        recoveryError('history_limit'),
      );
      expect(calls, isEmpty);
      expect(jsonEncode(task.toPrivateJson()), before);
      expect(
        task.retiredNativeAttempts.first.nativeOutput!.attemptId,
        'd' * 64,
      );
    },
  );
  test(
    'schema3 is closed and checks complete history owner, request and process chain',
    () async {
      final task = await recoveryTask().retirePreviousNativeProcess(
        checkCurrent: () {},
      );
      final raw = task.toPrivateJson();
      final entry = Map<String, dynamic>.from(
        (raw['retiredNativeAttempts'] as List).single as Map,
      );
      final foreign = {
        ...entry,
        'nativeOutput': {
          ...task.retiredNativeAttempts.single.nativeOutput!.toPrivateJson(),
          'bindingSha256': 'e' * 64,
        },
      };
      final repeatedAttempt = {
        ...entry,
        'nativeProcessStamp': 'c' * 64,
        'retiredByProcessStamp': 'e' * 64,
        'nativeOutput': {
          ...task.retiredNativeAttempts.single.nativeOutput!.toPrivateJson(),
          'processStamp': 'c' * 64,
        },
      };
      for (final mutation in <Map<String, dynamic>>[
        {...raw, 'extra': true},
        {...raw, 'schema': 3.0},
        {...raw, 'retiredNativeAttempts': []},
        {
          ...raw,
          'retiredNativeAttempts': [
            {...entry, 'extra': 1},
          ],
        },
        {
          ...raw,
          'retiredNativeAttempts': [
            {...entry, 'retiredByProcessStamp': 'e' * 64},
          ],
        },
        {
          ...raw,
          'retiredNativeAttempts': [
            {...entry, 'nativeProcessStamp': 'c' * 64},
          ],
        },
        {
          ...raw,
          'retiredNativeAttempts': [foreign],
        },
        {...raw, 'retiredNativeAttempts': List.filled(33, entry)},
        {
          ...raw,
          'nativeProcessStamp': 'e' * 64,
          'retiredNativeAttempts': [entry, repeatedAttempt],
        },
      ]) {
        expect(
          () => VideoSaveTaskState.fromPrivateJson(mutation),
          throwsFormatException,
        );
      }
    },
  );
}

Matcher recoveryError(String code) => throwsA(
  isA<VideoSaveTaskRecoveryException>().having((e) => e.code, 'code', code),
);

VideoSaveTaskState recoveryTask() {
  final binding = VideoSaveBinding(
    taskId: 'recover',
    principalHash: 'a' * 64,
    selection: VideoSaveSelection.fromSelection(
      SourceMediaSelection.choose(
        catalog(),
        videoId: 'video-80',
        audioId: 'audio-high',
      ),
    ),
  );
  final request = VideoBoundedOutputRequest.fromPrivateJson({
    'schema': 1,
    'executionId': binding.executionId,
    'bindingSha256': binding.digest,
    'processStamp': 'b' * 64,
    'attemptId': 'd' * 64,
    'container': binding.selection.container,
    'limitBytes': 4096,
    'previousClosedHandle': null,
  });
  return VideoSaveTaskState.begin(
    binding,
    nativeProcessStamp: 'b' * 64,
  ).withNativeOutput(request).withPhase(VideoSaveTaskPhase.nativeUnknown);
}
