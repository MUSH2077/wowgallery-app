import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_bounded_output.dart';
import 'package:wowgallery/plugins/video_publication.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_task_state.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';
import 'package:wowgallery/plugins/source_downloads.dart';

import 'video_save_selection_test.dart' show catalog;

VideoSaveTaskState task() => VideoSaveTaskState.begin(
  VideoSaveBinding(
    taskId: 'complete-native',
    principalHash: 'a' * 64,
    selection: VideoSaveSelection.fromSelection(
      SourceMediaSelection.choose(
        catalog(),
        videoId: 'video-80',
        audioId: 'audio-high',
      ),
    ),
  ),
  nativeProcessStamp: 'b' * 64,
);

Map<String, dynamic> requestJson(VideoSaveTaskState task) => {
  'schema': 1,
  'executionId': task.binding.executionId,
  'bindingSha256': task.binding.digest,
  'processStamp': task.nativeProcessStamp,
  'attemptId': 'c' * 64,
  'container': 'mp4',
  'limitBytes': 1000000,
  'previousClosedHandle': null,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'private task records the exact output attempt before native allocation',
    () {
      final initial = task();
      final request = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial),
      );
      final pending = initial.withNativeOutput(request);
      final raw = pending.toPrivateJson();
      expect(raw['schema'], 2);
      expect(raw['nativeOutput'], request.toPrivateJson());
      expect(pending.phase, VideoSaveTaskPhase.merging);
      final restored = VideoSaveTaskState.fromPrivateJson(
        jsonDecode(jsonEncode(raw)) as Map<String, dynamic>,
      );
      expect(restored.nativeOutput!.toPrivateJson(), request.toPrivateJson());
      expect(restored.binding.executionId, initial.binding.executionId);
      expect(restored.nativeProcessStamp, initial.nativeProcessStamp);
      final verifying = pending.withPhase(VideoSaveTaskPhase.verifying);
      expect(verifying.withNativeOutput(request), same(verifying));
    },
  );

  test(
    'output request survives the private store without entering public exports',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceDownloadStore(await SharedPreferences.getInstance());
      final initial = task();
      final native = initial.withNativeOutput(
        VideoBoundedOutputRequest.fromPrivateJson(requestJson(initial)),
      );
      final choice = initial.binding.selection;
      final row = SourceDownload(
        id: initial.binding.taskId,
        ref: AssetRef(
          choice.ref.work,
          choice.ref.id,
          variantId: choice.variantId,
        ),
        fileName: 'saved.mp4',
        mimeType: choice.mimeType,
        videoSelection: choice,
      ).withVideoTask(native);
      await store.save([row]);
      final restored = store.load().single;
      expect(restored.videoRecoveryBlocked, isFalse);
      expect(
        restored.videoTask!.nativeOutput!.toPrivateJson(),
        native.nativeOutput!.toPrivateJson(),
      );
      final exported = jsonEncode(store.exportRecords([restored]));
      for (final key in [
        'executionId',
        'bindingSha256',
        'processStamp',
        'nativeOutput',
        'attemptId',
        'previousClosedHandle',
        'limitBytes',
      ]) {
        expect(exported, isNot(contains('"$key":')));
      }
    },
  );
  for (final field in [
    'executionId',
    'bindingSha256',
    'processStamp',
    'container',
  ]) {
    test('an output attempt cannot cross the task $field', () {
      final initial = task();
      final raw = requestJson(initial)
        ..[field] = field == 'container' ? 'mkv' : 'd' * 64;
      final request = VideoBoundedOutputRequest.fromPrivateJson(raw);
      expect(() => initial.withNativeOutput(request), throwsFormatException);
    });
  }

  test('schema one remains readable without inventing an output attempt', () {
    final initial = task();
    final old = {
      'schema': 1,
      'binding': initial.binding.toPrivateJson(),
      'nativeProcessStamp': initial.nativeProcessStamp,
      'phase': 'inspecting',
      'publication': null,
    };
    final restored = VideoSaveTaskState.fromPrivateJson(old);
    expect(restored.phase, VideoSaveTaskPhase.inspecting);
    expect(restored.nativeOutput, isNull);
    expect(restored.binding.executionId, initial.binding.executionId);
  });

  test(
    'publication carries the original output request and forbids a new mux attempt',
    () {
      final initial = task();
      final output = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial),
      );
      final publication = VideoPublicationRequest(
        identity: VideoPublicationIdentity(
          executionId: initial.binding.executionId,
          bindingSha256: initial.binding.digest,
        ),
        path: '/private/video-save/owned/mux/partial.mp4',
        displayName: 'saved.mp4',
        mimeType: 'video/mp4',
        expectedBytes: 42,
        sha256: 'd' * 64,
      );
      final publishing = initial
          .withNativeOutput(output)
          .withPublication(publication);
      expect(publishing.nativeOutput!.toPrivateJson(), output.toPrivateJson());
      expect(
        publishing
            .withPhase(VideoSaveTaskPhase.publicationUnknown)
            .nativeOutput!
            .attemptId,
        output.attemptId,
      );
      final next = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial)..['attemptId'] = 'e' * 64,
      );
      expect(() => publishing.withNativeOutput(next), throwsFormatException);
    },
  );

  test(
    'an existing unknown output attempt cannot be replaced by fresh private JSON',
    () {
      final initial = task();
      final original = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial),
      );
      final unknown = initial
          .withNativeOutput(original)
          .withPhase(VideoSaveTaskPhase.nativeUnknown);
      final replacement = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial)
          ..['attemptId'] = 'e' * 64
          ..['previousClosedHandle'] = 'f' * 64,
      );
      expect(
        () => unknown.withNativeOutput(replacement),
        throwsFormatException,
      );
    },
  );
  test(
    'a same-process retry retains the exact closed predecessor before changing attempt',
    () async {
      final initial = task();
      final original = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial),
      );
      final pending = initial.withNativeOutput(original);
      final closed = await closedReceipt(original, returnCode: 255);
      final next = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial)
          ..['attemptId'] = 'e' * 64
          ..['previousClosedHandle'] = closed.handle,
      );
      final retry = pending.withNativeOutput(next, previousClosed: closed);
      expect(retry.nativeOutput!.attemptId, 'e' * 64);
      expect(retry.nativeOutput!.previousClosedHandle, closed.handle);
      expect(retry.phase, VideoSaveTaskPhase.merging);
      // A failed native exit can permit a new attempt; it is never success proof.
      expect(closed.nativeReturnCode, 255);
      expect(() => pending.withNativeOutput(next), throwsFormatException);
    },
  );
  for (final unresolved in ['proxy', 'exit', 'request']) {
    test('retry refuses a predecessor with unresolved $unresolved', () async {
      final initial = task();
      final original = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial),
      );
      final recorded = initial.withNativeOutput(original);
      final other = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial)..['attemptId'] = 'd' * 64,
      );
      if (unresolved == 'exit') {
        await expectLater(
          closedReceipt(original, returnCode: null),
          throwsA(
            isA<VideoBoundedOutputException>().having(
              (e) => e.code,
              'code',
              'protocol',
            ),
          ),
        );
        return;
      }
      final closed = await closedReceipt(
        unresolved == 'request' ? other : original,
        released: unresolved != 'proxy',
        returnCode: unresolved == 'exit' ? null : 0,
      );
      final next = VideoBoundedOutputRequest.fromPrivateJson(
        requestJson(initial)
          ..['attemptId'] = 'e' * 64
          ..['previousClosedHandle'] = closed.handle,
      );
      expect(
        () => recorded.withNativeOutput(next, previousClosed: closed),
        throwsFormatException,
      );
    });
  }
  test(
    'schema two rejects missing, extra or foreign output request metadata',
    () {
      final initial = task();
      final pending = initial.withNativeOutput(
        VideoBoundedOutputRequest.fromPrivateJson(requestJson(initial)),
      );
      for (final mutation in ['missing', 'fd', 'foreign', 'process']) {
        final raw =
            jsonDecode(jsonEncode(pending.toPrivateJson()))
                as Map<String, dynamic>;
        final output = raw['nativeOutput'] as Map<String, dynamic>;
        switch (mutation) {
          case 'missing':
            raw.remove('nativeOutput');
          case 'fd':
            output['fd'] = 42;
          case 'foreign':
            output['bindingSha256'] = 'f' * 64;
          case 'process':
            output['processStamp'] = 'e' * 64;
        }
        expect(
          () => VideoSaveTaskState.fromPrivateJson(raw),
          throwsFormatException,
        );
      }
    },
  );
}

Future<VideoBoundedOutputReceipt> closedReceipt(
  VideoBoundedOutputRequest request, {
  int? returnCode = 0,
  bool released = true,
}) async {
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  final root = Directory('${Directory.current.path}/.dart_tool/native-state');
  const handle =
      'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';
  final workspace = p.join(
    p.normalize(root.absolute.path),
    sha256.convert(utf8.encode(request.executionId)).toString(),
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'queryBoundedVideoOutput');
        return {
          ...request.toPrivateJson(),
          'handle': handle,
          'path': p.join(
            workspace,
            'mux-$handle',
            'partial.${request.container}',
          ),
          'phase': 'closed',
          'sizeBytes': 42,
          'revoked': false,
          'objectChanged': false,
          'proxyReleased': released,
          'fd': null,
          'sessionId': 17,
          'nativeReturnCode': returnCode,
        };
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  return VideoBoundedOutput.query(request, handle: handle, stagingRoot: root);
}
