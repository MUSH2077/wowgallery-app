import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_bounded_output.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';

import 'video_save_selection_test.dart' show catalog;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  late Directory parent, root;
  late VideoSaveWorkspace workspace;
  final calls = <MethodCall>[];
  late Map<String, Object?> receipt;
  Future<void> Function(MethodCall)? beforeReply;
  Map<String, Object?> Function(Map<String, Object?>)? changeReply;
  var current = true;
  const stamp =
      'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
  const handle =
      'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd';
  setUp(() async {
    current = true;
    calls.clear();
    beforeReply = null;
    changeReply = null;
    parent = await (await Directory(
      '.dart_tool/bounded-output-tests',
    ).create(recursive: true)).createTemp('case-');
    root = await Directory(path.join(parent.path, 'video-save')).create();
    final binding = VideoSaveBinding(
      taskId: 'task',
      principalHash: 'a' * 64,
      selection: VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          catalog(),
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      ),
    );
    workspace = await VideoSaveWorkspace.open(
      root,
      binding,
      isCurrent: () => current,
    );
    receipt = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'getHostProcessIdentity') {
            return {'schema': 1, 'stamp': stamp};
          }
          if (call.method == 'allocateBoundedVideoOutput') {
            final request = Map<String, Object?>.from(call.arguments as Map);
            receipt = {
              ...request,
              'handle': handle,
              'path': path.join(
                workspace.directory.path,
                'mux-$handle',
                'partial.mp4',
              ),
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
              'phase': 'armed',
              'sessionId': (call.arguments as Map)['sessionId'],
            };
          }
          if (call.method == 'revokeBoundedVideoOutput') {
            receipt = {...receipt, 'revoked': true};
          }
          if (call.method == 'closeBoundedVideoOutput') {
            receipt = {
              ...receipt,
              'phase': 'closed',
              'fd': null,
              'proxyReleased': true,
            };
          }
          await beforeReply?.call(call);
          return changeReply?.call(Map.of(receipt)) ?? receipt;
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await workspace.close();
    await parent.delete(recursive: true);
  });
  void check() {
    if (!current) throw StateError('source revoked');
  }

  test(
    'prepares a pure exact private request before allocating any descriptor',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final json = request.toPrivateJson();
      expect(
        json.keys,
        unorderedEquals([
          'schema',
          'executionId',
          'bindingSha256',
          'processStamp',
          'attemptId',
          'container',
          'limitBytes',
          'previousClosedHandle',
        ]),
      );
      expect(json['processStamp'], stamp);
      expect(json['attemptId'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(json['previousClosedHandle'], isNull);
      expect(
        VideoBoundedOutputRequest.fromPrivateJson(json).toPrivateJson(),
        json,
      );
      expect(calls.map((c) => c.method), ['getHostProcessIdentity']);
    },
  );
  test(
    'allocates only for the held original workspace and adopts an opaque descriptor',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final job = VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      );
      final lease = await job.result;
      expect(lease.nativeDescriptor, 17);
      expect(lease.lastReceipt.handle, handle);
      expect(lease.lastReceipt.nativeReturnCode, isNull);
      expect(
        calls
            .singleWhere((c) => c.method == 'allocateBoundedVideoOutput')
            .arguments,
        request.toPrivateJson(),
      );
      expect(job.nativeOutcomeUnknown, isFalse);
    },
  );
  test(
    'pre-IPC arm evidence belongs only to its original lease and session',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final first = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      ).result;
      final second = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      ).result;
      await workspace.close();
      try {
        await first.arm(23);
        fail('closed workspace must reject before IPC');
      } on VideoBoundedOutputArmNotInvoked catch (proof) {
        expect(proof.error, isA<VideoSaveWorkspaceException>());
        expect(proof.confirmsInvocation(first, 23), isTrue);
        expect(proof.confirmsInvocation(second, 23), isFalse);
        expect(proof.confirmsInvocation(first, 24), isFalse);
      }
      expect(
        calls.any((call) => call.method == 'armBoundedVideoOutput'),
        isFalse,
      );
    },
  );
  test(
    'closed workspace after allocation preserves local receipt and revokes original endpoint',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      beforeReply = (call) async {
        if (call.method == 'allocateBoundedVideoOutput') {
          await workspace.close();
        }
      };
      final job = VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      );
      await expectLater(
        job.result,
        throwsA(isA<VideoSaveWorkspaceException>()),
      );
      expect(job.recovery?.lastReceipt.handle, handle);
      await Future<void>.delayed(Duration.zero);
      expect(calls.any((c) => c.method == 'revokeBoundedVideoOutput'), isTrue);
      expect(calls.any((c) => c.method == 'closeBoundedVideoOutput'), isFalse);
      expect(() => job.recovery!.nativeDescriptor, throwsA(anything));
    },
  );
  test(
    'late account revocation retains ownership without closing unknown JNI',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      beforeReply = (call) async {
        if (call.method == 'allocateBoundedVideoOutput') current = false;
      };
      final job = VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      );
      await expectLater(job.result, throwsA(anything));
      final lease = job.recovery!;
      expect(() => lease.nativeDescriptor, throwsA(anything));
      expect((await lease.query()).handle, handle);
      expect((await lease.revoke()).revoked, isTrue);
      expect(calls.any((c) => c.method == 'closeBoundedVideoOutput'), isFalse);
      expect(job.nativeOutcomeUnknown, isFalse);
    },
  );
  test(
    'malformed allocation reply remains unknown and exact request supports discovery',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      changeReply = (json) => {...json, 'fd': 17.0};
      final job = VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      );
      await expectLater(
        job.result,
        throwsA(isA<VideoBoundedOutputException>()),
      );
      expect(job.nativeOutcomeUnknown, isTrue);
      expect(job.recovery, isNull);
      changeReply = null;
      current = false;
      final found = await VideoBoundedOutput.discover(
        request,
        stagingRoot: root,
      );
      expect(found?.handle, handle);
      expect(calls.last.arguments, request.toPrivateJson());
      expect(calls.any((c) => c.method == 'closeBoundedVideoOutput'), isFalse);
    },
  );
  test(
    'receipt numeric types and owner exact identity reject permissive equality',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      changeReply = (json) => {...json, 'limitBytes': 128.0};
      await expectLater(
        VideoBoundedOutputAllocation.start(
          request,
          workspace: workspace,
          checkCurrent: check,
        ).result,
        throwsA(isA<VideoBoundedOutputException>()),
      );
    },
  );
  test(
    'arm receipt cannot replace original handle and local recovery identity',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final lease = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      ).result;
      changeReply = (json) => {
        ...json,
        'handle': 'e' * 64,
        'path': path.join(
          workspace.directory.path,
          'mux-${'e' * 64}',
          'partial.mp4',
        ),
      };
      await expectLater(
        lease.arm(23),
        throwsA(isA<VideoBoundedOutputException>()),
      );
      expect(lease.lastReceipt.handle, handle);
    },
  );
  test(
    'completed local receipt permits fresh attempt while exact original DTO stays immutable',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final lease = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      ).result;
      final closed = await lease.close();
      final retry = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mkv',
        limitBytes: 256,
        checkCurrent: check,
        previousClosed: closed,
      );
      expect(retry.attemptId, isNot(request.attemptId));
      expect(retry.previousClosedHandle, handle);
      expect(request.previousClosedHandle, isNull);
      expect(
        VideoBoundedOutputRequest.fromPrivateJson(
          request.toPrivateJson(),
        ).processStamp,
        stamp,
      );
      await expectLater(
        VideoBoundedOutputRequest.prepare(
          workspace,
          container: 'mp4',
          limitBytes: 128,
          checkCurrent: check,
          previousClosed: lease.lastReceipt,
        ),
        completes,
      );
    },
  );
  test(
    'pure private parsing preserves prior process and rejects schema/type/size drift without IPC',
    () async {
      final prepared = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 9007199254740991,
        checkCurrent: check,
      );
      final valid = {...prepared.toPrivateJson(), 'processStamp': '1' * 64};
      calls.clear();
      expect(
        VideoBoundedOutputRequest.fromPrivateJson(valid).processStamp,
        '1' * 64,
      );
      for (final raw in <Map<String, dynamic>>[
        {...valid, 'extra': 1},
        {...valid}..remove('previousClosedHandle'),
        {...valid, 'schema': 1.0},
        {...valid, 'limitBytes': 128.0},
        {...valid, 'limitBytes': 9007199254740992},
        {...valid, 'attemptId': '0' * 63},
        {...valid, 'previousClosedHandle': 'invalid'},
      ]) {
        expect(
          () => VideoBoundedOutputRequest.fromPrivateJson(raw),
          throwsFormatException,
        );
      }
      expect(calls, isEmpty);
    },
  );
  for (final change in <String, Map<String, Object?>>{
    'foreign attempt': {'attemptId': 'f' * 64},
    'foreign process': {'processStamp': 'e' * 64},
    'oversized extent': {'sizeBytes': 129},
    'negative extent': {'sizeBytes': -1},
    'numeric bool': {'revoked': 0},
    'unknown child': {'child': {}},
    'unknown phase': {'phase': 'done'},
    'native code without session': {'nativeReturnCode': 0},
    'closed native session without completion': {
      'phase': 'closed',
      'fd': null,
      'sessionId': 23,
    },
    'allocated native session': {'sessionId': 23},
    'unbounded descriptor': {'fd': 2147483648},
    'relative path': {'path': 'partial.mp4'},
  }.entries) {
    test(
      'rejects ${change.key} reply and keeps request for local recovery',
      () async {
        final request = await VideoBoundedOutputRequest.prepare(
          workspace,
          container: 'mp4',
          limitBytes: 128,
          checkCurrent: check,
        );
        changeReply = (json) => {...json, ...change.value};
        final job = VideoBoundedOutputAllocation.start(
          request,
          workspace: workspace,
          checkCurrent: check,
        );
        await expectLater(
          job.result,
          throwsA(isA<VideoBoundedOutputException>()),
        );
        expect(job.nativeOutcomeUnknown, isTrue);
        expect(
          calls.any((c) => c.method == 'closeBoundedVideoOutput'),
          isFalse,
        );
      },
    );
  }
  test(
    'original saved request cannot adopt allocation under a new actual process',
    () async {
      final saved = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final request = VideoBoundedOutputRequest.fromPrivateJson({
        ...saved.toPrivateJson(),
        'processStamp': '1' * 64,
      });
      final job = VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      );
      await expectLater(
        job.result,
        throwsA(isA<VideoBoundedOutputException>()),
      );
      expect(job.nativeOutcomeUnknown, isFalse);
      expect(
        calls.any((c) => c.method == 'allocateBoundedVideoOutput'),
        isFalse,
      );
    },
  );
  test(
    'armed unknown receipt cannot prepare retry; completed code is retained without saving grant',
    () async {
      final request = await VideoBoundedOutputRequest.prepare(
        workspace,
        container: 'mp4',
        limitBytes: 128,
        checkCurrent: check,
      );
      final lease = await VideoBoundedOutputAllocation.start(
        request,
        workspace: workspace,
        checkCurrent: check,
      ).result;
      final armed = await lease.arm(23);
      expect(armed.sessionId, 23);
      expect(armed.nativeReturnCode, isNull);
      await expectLater(
        VideoBoundedOutputRequest.prepare(
          workspace,
          container: 'mp4',
          limitBytes: 128,
          checkCurrent: check,
          previousClosed: armed,
        ),
        throwsA(isA<VideoBoundedOutputException>()),
      );
      receipt = {...receipt, 'nativeReturnCode': 1};
      final closed = await lease.close();
      expect(closed.nativeReturnCode, 1);
      expect(
        (await VideoBoundedOutputRequest.prepare(
          workspace,
          container: 'mp4',
          limitBytes: 128,
          checkCurrent: check,
          previousClosed: closed,
        )).previousClosedHandle,
        handle,
      );
    },
  );
}
