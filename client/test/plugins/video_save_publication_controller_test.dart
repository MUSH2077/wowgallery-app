import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_publication.dart';
import 'package:wowgallery/plugins/video_save_publication_controller.dart';
import 'package:wowgallery/plugins/video_save_selection.dart';
import 'package:wowgallery/plugins/video_save_task_state.dart';
import 'package:wowgallery/plugins/video_save_workspace.dart';

import 'video_save_selection_test.dart' show catalog;

const savedUri = 'content://media/external_primary/video/media/123';

class Fixture {
  Fixture() {
    final binding = VideoSaveBinding(
      taskId: 'publication-1',
      principalHash: 'a' * 64,
      selection: VideoSaveSelection.fromSelection(
        SourceMediaSelection.choose(
          catalog(),
          videoId: 'video-80',
          audioId: 'audio-high',
        ),
      ),
    );
    initial = VideoSaveTaskState.begin(
      binding,
      nativeProcessStamp: 'b' * 64,
    ).withPhase(VideoSaveTaskPhase.verifying);
    request = VideoPublicationRequest(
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
  }
  late final VideoSaveTaskState initial;
  late final VideoPublicationRequest request;
  final events = <String>[];
  var phase = 'absent';
  bool ownerCurrent = true, permissionCurrent = true;

  Map<String, Object?> receipt() => {
    'schema': 1,
    ...request.identity.toPrivateJson(),
    'phase': phase,
    'uri':
        ['prepared', 'publishing', 'published', 'acknowledged'].contains(phase)
        ? savedUri
        : null,
    'reason': null,
  };
  Future<Object?> native(MethodCall call) async {
    events.add(call.method);
    switch (call.method) {
      case 'readExactVideoPublication':
        expect(call.arguments, request.toPrivateJson());
      case 'prepareVideoPublication':
        phase = 'prepared';
      case 'publishVideoPublication':
        phase = 'published';
      case 'ackVideoPublication':
        phase = 'acknowledged';
      case 'cancelExactVideoPublication':
        expect(call.arguments, request.toPrivateJson());
        if (phase != 'published' && phase != 'acknowledged') {
          phase = 'cancelled';
        }
      default:
        throw StateError('Unexpected native method');
    }
    return receipt();
  }

  Future<void> persist(VideoSaveTaskState state, {String? commitUri}) async {
    events.add('persist:${state.phase.name}:${commitUri ?? "none"}');
  }

  Future<void> permission(
    VideoSaveTaskState state,
    VideoPublicationRequest request,
    Future<void> Function(void Function()) action,
  ) async {
    events.add('fresh permission');
    void check() {
      if (!permissionCurrent) throw StateError('permission revoked');
    }

    check();
    await action(check);
    check();
  }

  VideoSavePublicationController controller({
    VideoSaveTaskState? state,
    String? initialCommittedUri,
    PersistVideoPublication? persistOverride,
    WithFreshPublicationPermission? permissionOverride,
  }) => VideoSavePublicationController(
    initial: state ?? initial,
    initialCommittedUri: initialCommittedUri,
    bridge: VideoPublicationBridge(isCurrent: () => ownerCurrent),
    persist: persistOverride ?? persist,
    withFreshPermission: permissionOverride ?? permission,
    checkCurrent: () {
      if (!ownerCurrent) throw StateError('owner revoked');
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  recoveryCases(channel);
  cancellationCases(channel);
  isolationCases(channel);
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  test(
    'persists original request and exact URI before native acknowledgment',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final outcome = await fixture.controller().publish(fixture.request);
      expect(outcome.disposition, VideoSavePublicationDisposition.acknowledged);
      expect(fixture.events, [
        'persist:publishing:none',
        'readExactVideoPublication',
        'fresh permission',
        'prepareVideoPublication',
        'fresh permission',
        'publishVideoPublication',
        'persist:publishing:$savedUri',
        'ackVideoPublication',
        'persist:acknowledged:none',
      ]);
    },
  );
}

void isolationCases(MethodChannel channel) {
  test(
    'repeated cancelled recovery never restarts or repeats native cancellation',
    () async {
      final fixture = Fixture()..phase = 'prepared';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.cancelled,
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.cancelled,
      );
      expect(
        fixture.events.where((event) => event == 'cancelExactVideoPublication'),
        hasLength(1),
      );
    },
  );

  test(
    'a URI conflict preserves both records and cannot acknowledge or cancel',
    () async {
      final fixture = Fixture()..phase = 'published';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
        initialCommittedUri: 'content://media/external_primary/video/media/999',
      );
      expect(
        (await controller.reconcile()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(fixture.events, [
        'readExactVideoPublication',
        'readExactVideoPublication',
      ]);
    },
  );

  test(
    'request persistence outcome unknown retains the original request without native submission',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        persistOverride: (_, {commitUri}) async =>
            throw StateError('database unknown'),
      );
      final result = await controller.publish(fixture.request);
      expect(
        result.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        result.originalRequest!.toPrivateJson(),
        fixture.request.toPrivateJson(),
      );
      expect(fixture.events, isEmpty);
      final changed = VideoPublicationRequest.fromPrivateJson({
        ...fixture.request.toPrivateJson(),
        'sha256': 'd' * 64,
      });
      expect(() => controller.publish(changed), throwsFormatException);
    },
  );

  test(
    'native await owner revocation is sticky for later writes and recovery',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final result = await fixture.native(call);
            if (call.method == 'prepareVideoPublication') {
              fixture.ownerCurrent = false;
            }
            return result;
          });
      final controller = fixture.controller();
      await expectLater(controller.publish(fixture.request), throwsA(anything));
      final before = List<String>.from(fixture.events);
      fixture.ownerCurrent = true;
      expect(() => controller.publish(fixture.request), throwsA(anything));
      expect(() => controller.reconcile(), throwsA(anything));
      expect(fixture.events, before);
    },
  );

  test(
    'an absent receipt containing a URI cannot authorize a new prepare',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {...fixture.receipt(), 'uri': savedUri},
          );
      final result = await fixture.controller().publish(fixture.request);
      expect(
        result.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        fixture.events.where((event) => event == 'fresh permission'),
        isEmpty,
      );
    },
  );

  test(
    'a cancelled receipt containing a URI does not establish settlement',
    () async {
      final fixture = Fixture()..phase = 'cancelled';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {...fixture.receipt(), 'uri': savedUri},
          );
      final result = await fixture
          .controller(
            state: fixture.initial
                .withPublication(fixture.request)
                .withPhase(VideoSaveTaskPhase.cancelling),
          )
          .reconcile();
      expect(
        result.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
    },
  );
}

void cancellationCases(MethodChannel channel) {
  test(
    'logout still permits cancelling only the original prepared publication',
    () async {
      final fixture = Fixture()
        ..phase = 'prepared'
        ..permissionCurrent = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
      );
      final result = await controller.cancel();
      expect(result.disposition, VideoSavePublicationDisposition.cancelled);
      expect(fixture.events, [
        'persist:cancelling:none',
        'cancelExactVideoPublication',
        'readExactVideoPublication',
        'persist:cancelled:none',
      ]);
    },
  );

  test(
    'cancel interrupts an owned submitted copy and fences its late response',
    () async {
      final fixture = Fixture();
      final started = Completer<void>(), copy = Completer<Object?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'prepareVideoPublication') {
              fixture.events.add(call.method);
              started.complete();
              return copy.future;
            }
            final result = await fixture.native(call);
            if (call.method == 'cancelExactVideoPublication') {
              copy.complete(fixture.receipt());
            }
            return result;
          });
      final controller = fixture.controller();
      final advance = controller.publish(fixture.request);
      await started.future;
      final cancelled = await controller.cancel();
      await advance;
      expect(cancelled.disposition, VideoSavePublicationDisposition.cancelled);
      expect(fixture.events, isNot(contains('publishVideoPublication')));
      expect(
        fixture.events.where((event) => event == 'readExactVideoPublication'),
        hasLength(2),
      );
      expect(fixture.events.last, 'persist:cancelled:none');
    },
  );

  test(
    'URI persistence in flight wins over cancellation without deleting the row',
    () async {
      final fixture = Fixture();
      final started = Completer<void>(), finish = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        persistOverride: (state, {commitUri}) async {
          if (commitUri != null) {
            started.complete();
            await finish.future;
          }
          await fixture.persist(state, commitUri: commitUri);
        },
      );
      final advance = controller.publish(fixture.request);
      await started.future;
      final cancellation = controller.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(fixture.events, isNot(contains('cancelExactVideoPublication')));
      finish.complete();
      final results = await Future.wait([advance, cancellation]);
      expect(
        results.every(
          (result) =>
              result.disposition ==
              VideoSavePublicationDisposition.acknowledged,
        ),
        isTrue,
      );
      expect(
        fixture.events.where((event) => event == 'ackVideoPublication'),
        hasLength(1),
      );
      expect(fixture.events, isNot(contains('cancelExactVideoPublication')));
    },
  );

  test(
    'URI commit reply loss never permits destructive cancellation',
    () async {
      final fixture = Fixture();
      var lose = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        persistOverride: (state, {commitUri}) async {
          await fixture.persist(state, commitUri: commitUri);
          if (commitUri != null && lose) {
            lose = false;
            throw StateError('lost database reply');
          }
        },
      );
      expect(
        (await controller.publish(fixture.request)).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      fixture.permissionCurrent = false;
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.acknowledged,
      );
      expect(fixture.events, isNot(contains('cancelExactVideoPublication')));
      expect(
        fixture.events.where((event) => event == 'publishVideoPublication'),
        hasLength(1),
      );
    },
  );

  test(
    'lost cancel retains intent and readback does not resend cancellation',
    () async {
      final fixture = Fixture()..phase = 'prepared';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final result = await fixture.native(call);
            if (call.method == 'cancelExactVideoPublication') {
              throw PlatformException(code: 'reply_lost');
            }
            return result;
          });
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
      );
      final unknown = await controller.cancel();
      expect(
        unknown.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(unknown.state.phase, VideoSaveTaskPhase.cancelling);
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.cancelled,
      );
      expect(
        fixture.events.where((event) => event == 'cancelExactVideoPublication'),
        hasLength(1),
      );
    },
  );

  test(
    'recovered URI commitment and unknown native state forbid cancellation',
    () async {
      final fixture = Fixture()..phase = 'unknown';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
        initialCommittedUri: savedUri,
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        fixture.events.where((event) => event.contains('VideoPublication')),
        ['readExactVideoPublication'],
      );
    },
  );

  test(
    'recovered cancelling unknown outcome cannot repeat a cancel write',
    () async {
      final fixture = Fixture()..phase = 'unknown';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial
            .withPublication(fixture.request)
            .withPhase(VideoSaveTaskPhase.cancelling),
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(fixture.events, isNot(contains('cancelExactVideoPublication')));
    },
  );

  test(
    'first explicit cancel can settle an exact partial pending copy',
    () async {
      final fixture = Fixture()..phase = 'unknown';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial
            .withPublication(fixture.request)
            .withPhase(VideoSaveTaskPhase.publicationUnknown),
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.cancelled,
      );
      expect(fixture.events, [
        'persist:cancelling:none',
        'cancelExactVideoPublication',
        'readExactVideoPublication',
        'persist:cancelled:none',
      ]);
    },
  );

  test(
    'restored cancelling prepared state is read back without cancellation',
    () async {
      final fixture = Fixture()..phase = 'prepared';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial
            .withPublication(fixture.request)
            .withPhase(VideoSaveTaskPhase.cancelling),
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(fixture.events, ['readExactVideoPublication']);
    },
  );

  test(
    'cancel after already published accounts for completion without fresh source permission',
    () async {
      final fixture = Fixture()
        ..phase = 'published'
        ..permissionCurrent = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.acknowledged,
      );
      expect(fixture.events, [
        'persist:cancelling:none',
        'cancelExactVideoPublication',
        'readExactVideoPublication',
        'persist:publishing:$savedUri',
        'ackVideoPublication',
        'persist:acknowledged:none',
      ]);
    },
  );

  test(
    'a committed URI cannot be erased by a cancelled native receipt',
    () async {
      final fixture = Fixture()..phase = 'cancelled';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
        initialCommittedUri: savedUri,
      );
      final outcome = await controller.cancel();
      expect(
        outcome.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(outcome.state.phase, VideoSaveTaskPhase.publishing);
      expect(fixture.events, ['readExactVideoPublication']);
    },
  );

  test(
    'an unknown cancel intent write never resends the destructive request',
    () async {
      final fixture = Fixture()..phase = 'prepared';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
        persistOverride: (_, {commitUri}) async =>
            throw StateError('reply lost'),
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        (await controller.cancel()).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(fixture.events, ['readExactVideoPublication']);
    },
  );

  test(
    'a cancelled reply needs independent exact readback before settlement',
    () async {
      final fixture = Fixture()..phase = 'prepared';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final result = await fixture.native(call);
            if (call.method == 'readExactVideoPublication') {
              return {...fixture.receipt(), 'phase': 'unknown'};
            }
            return result;
          });
      final controller = fixture.controller(
        state: fixture.initial.withPublication(fixture.request),
      );
      final result = await controller.cancel();
      expect(
        result.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(result.state.phase, VideoSaveTaskPhase.cancelling);
      expect(fixture.events, [
        'persist:cancelling:none',
        'cancelExactVideoPublication',
        'readExactVideoPublication',
      ]);
    },
  );
}

void recoveryCases(MethodChannel channel) {
  test(
    'lost publish reply is reconciled on the same request without a second publish',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final result = await fixture.native(call);
            if (call.method == 'publishVideoPublication') {
              throw PlatformException(code: 'reply_lost');
            }
            return result;
          });
      final controller = fixture.controller();
      final unknown = await controller.publish(fixture.request);
      expect(
        unknown.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(unknown.state.phase, VideoSaveTaskPhase.publicationUnknown);
      fixture.permissionCurrent = false;
      final recovered = await controller.reconcile();
      expect(
        recovered.disposition,
        VideoSavePublicationDisposition.acknowledged,
      );
      expect(recovered.uri, savedUri);
      expect(
        fixture.events.where((event) => event == 'publishVideoPublication'),
        hasLength(1),
      );
      expect(
        fixture.events.where((event) => event == 'prepareVideoPublication'),
        hasLength(1),
      );
      expect(
        fixture.events.where((event) => event == 'fresh permission'),
        hasLength(2),
      );
    },
  );

  test(
    'lost acknowledgment uses exact readback and does not acknowledge twice',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final result = await fixture.native(call);
            if (call.method == 'ackVideoPublication') {
              throw PlatformException(code: 'reply_lost');
            }
            return result;
          });
      final controller = fixture.controller();
      expect(
        (await controller.publish(fixture.request)).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        (await controller.reconcile()).disposition,
        VideoSavePublicationDisposition.acknowledged,
      );
      expect(
        fixture.events.where((event) => event == 'ackVideoPublication'),
        hasLength(1),
      );
    },
  );

  test(
    'acknowledged recovery preserves the terminal phase without source permission',
    () async {
      final fixture = Fixture()
        ..phase = 'acknowledged'
        ..permissionCurrent = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final state = fixture.initial
          .withPublication(fixture.request)
          .withPhase(VideoSaveTaskPhase.acknowledged);
      final result = await fixture.controller(state: state).reconcile();
      expect(result.disposition, VideoSavePublicationDisposition.acknowledged);
      expect(fixture.events, [
        'readExactVideoPublication',
        'persist:acknowledged:$savedUri',
      ]);
    },
  );

  test('unknown recovery never automatically repeats a native write', () async {
    final fixture = Fixture()..phase = 'unknown';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, fixture.native);
    final controller = fixture.controller(
      state: fixture.initial
          .withPublication(fixture.request)
          .withPhase(VideoSaveTaskPhase.publicationUnknown),
    );
    final result = await controller.reconcile();
    expect(
      result.disposition,
      VideoSavePublicationDisposition.needsReconciliation,
    );
    expect(
      fixture.events.where((event) => event.contains('VideoPublication')),
      ['readExactVideoPublication'],
    );
  });

  test('permission denial triggers no native copying or publishing', () async {
    final fixture = Fixture();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, fixture.native);
    final controller = fixture.controller(
      permissionOverride: (_, __, ___) async => throw StateError('denied'),
    );
    await expectLater(controller.publish(fixture.request), throwsStateError);
    expect(
      fixture.events.where(
        (event) =>
            event == 'prepareVideoPublication' ||
            event == 'publishVideoPublication',
      ),
      isEmpty,
    );
  });

  test('a permission provider cannot omit its action', () async {
    final fixture = Fixture();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, fixture.native);
    final controller = fixture.controller(
      permissionOverride: (_, __, ___) async {},
    );
    expect(
      (await controller.publish(fixture.request)).disposition,
      VideoSavePublicationDisposition.needsReconciliation,
    );
    expect(fixture.events, [
      'persist:publishing:none',
      'readExactVideoPublication',
    ]);
  });

  test(
    'duplicate action cannot be hidden by the permission provider',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        permissionOverride: (_, __, action) async {
          await action(() {});
          try {
            await action(() {});
          } catch (_) {
            /* Deliberately broken provider. */
          }
        },
      );
      expect(
        (await controller.publish(fixture.request)).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        fixture.events.where((event) => event == 'prepareVideoPublication'),
        hasLength(1),
      );
      expect(fixture.events, isNot(contains('publishVideoPublication')));
    },
  );

  test(
    'early scope completion fences its action and rejects late reentry',
    () async {
      final fixture = Fixture();
      final prepared = Completer<Object?>();
      Future<void> Function(void Function())? retained;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'prepareVideoPublication') {
              fixture.events.add(call.method);
              return prepared.future;
            }
            return fixture.native(call);
          });
      final controller = fixture.controller(
        permissionOverride: (_, __, action) async {
          retained = action;
          unawaited(action(() {}));
        },
      );
      expect(
        (await controller.publish(fixture.request)).disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      fixture.phase = 'prepared';
      prepared.complete(fixture.receipt());
      await Future<void>.delayed(Duration.zero);
      await expectLater(retained!(() {}), throwsA(anything));
      expect(fixture.events, isNot(contains('publishVideoPublication')));
      expect(
        fixture.events.where(
          (event) => event.startsWith('persist:') && event.contains(savedUri),
        ),
        isEmpty,
      );
    },
  );

  test(
    'concurrent publish callers share one original native operation',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller();
      final results = await Future.wait([
        controller.publish(fixture.request),
        controller.publish(fixture.request),
      ]);
      expect(
        results.every(
          (result) =>
              result.disposition ==
              VideoSavePublicationDisposition.acknowledged,
        ),
        isTrue,
      );
      expect(
        fixture.events.where((event) => event == 'publishVideoPublication'),
        hasLength(1),
      );
    },
  );

  test(
    'URI persistence failure does not acknowledge or lose the original request',
    () async {
      final fixture = Fixture();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, fixture.native);
      final controller = fixture.controller(
        persistOverride: (state, {commitUri}) async {
          await fixture.persist(state, commitUri: commitUri);
          if (commitUri != null) throw StateError('commit reply lost');
        },
      );
      final result = await controller.publish(fixture.request);
      expect(
        result.disposition,
        VideoSavePublicationDisposition.needsReconciliation,
      );
      expect(
        result.state.publication!.toPrivateJson(),
        fixture.request.toPrivateJson(),
      );
      expect(fixture.events, isNot(contains('ackVideoPublication')));
    },
  );
}
