import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_publication.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_task_state.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';

import 'video_save_selection_test.dart' show catalog;

void main() {
  test(
    'a private task restores the original execution before publication retry',
    () {
      final selection = VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          catalog(),
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      );
      final binding = VideoSaveBinding(
        taskId: 'complete-1',
        principalHash: 'a' * 64,
        selection: selection,
      );
      final task = VideoSaveTaskState.begin(
        binding,
        nativeProcessStamp: 'b' * 64,
      );
      final request = VideoPublicationRequest(
        identity: VideoPublicationIdentity(
          executionId: binding.executionId,
          bindingSha256: binding.digest,
        ),
        path: '/private/video-save/owned/mux/complete.mp4',
        displayName: 'saved.mp4',
        mimeType: 'video/mp4',
        expectedBytes: 42,
        sha256: 'c' * 64,
      );
      final pending = task.withPublication(request);
      final restored = VideoSaveTaskState.fromPrivateJson(
        jsonDecode(jsonEncode(pending.toPrivateJson())) as Map<String, dynamic>,
      );
      expect(restored.binding.executionId, binding.executionId);
      expect(restored.binding.principalHash, binding.principalHash);
      expect(restored.binding.selection.variantId, selection.variantId);
      expect(restored.phase, VideoSaveTaskPhase.publishing);
      expect(restored.publication!.identity.bindingSha256, binding.digest);
    },
  );
  test('unknown schema, private fields and process identity cannot resume', () {
    final selection = VideoSaveSelection.fromSelection(
      SourceMediaSelection.choose(
        catalog(),
        videoId: 'video-80',
        audioId: 'audio-high',
      ),
    );
    final binding = VideoSaveBinding(
      taskId: 'complete-1',
      principalHash: 'a' * 64,
      selection: selection,
    );
    final task = VideoSaveTaskState.begin(
      binding,
      nativeProcessStamp: 'b' * 64,
    );
    for (final mutation in ['schema', 'extra', 'process', 'phase']) {
      final raw = task.toPrivateJson();
      switch (mutation) {
        case 'schema':
          raw['schema'] = 2;
        case 'extra':
          raw['headers'] = {'Cookie': 'not-permitted'};
        case 'process':
          raw['nativeProcessStamp'] = '../wrong';
        case 'phase':
          raw['phase'] = 'completed';
      }
      expect(
        () => VideoSaveTaskState.fromPrivateJson(raw),
        throwsFormatException,
      );
    }
    for (final phase in [
      VideoSaveTaskPhase.publishing,
      VideoSaveTaskPhase.publicationUnknown,
      VideoSaveTaskPhase.acknowledged,
    ]) {
      expect(() => task.withPhase(phase), throwsFormatException);
    }
    expect(
      () => task
          .withPhase(VideoSaveTaskPhase.cancelled)
          .withPhase(VideoSaveTaskPhase.staging),
      throwsFormatException,
    );
  });
}
