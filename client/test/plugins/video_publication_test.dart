import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wowgallery/plugins/video_publication.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.wowgallery.wowgallery/local_storage');
  final identity = VideoPublicationIdentity(
    executionId: 'a' * 64,
    bindingSha256: 'b' * 64,
  );
  Map<String, dynamic> receipt(String phase, {String? uri}) => {
    'schema': 1,
    ...identity.toPrivateJson(),
    'phase': phase,
    'uri': uri,
    'reason': null,
  };
  const uri = 'content://media/external_primary/video/media/123';
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  test(
    'exact readback sends the immutable complete request without preparing',
    () async {
      final request = VideoPublicationRequest(
        identity: identity,
        path: '/private/video-save/complete.mp4',
        displayName: 'saved.mp4',
        mimeType: 'video/mp4',
        expectedBytes: 42,
        sha256: 'c' * 64,
      );
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return receipt('published', uri: uri);
          });
      final read = await VideoPublicationBridge(
        isCurrent: () => true,
      ).readbackExact(request);
      expect(read.uri, uri);
      expect(calls.single.method, 'readExactVideoPublication');
      expect(calls.single.arguments, request.toPrivateJson());
    },
  );
  test('lost publication reply stays unresolved and does not resend', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          throw PlatformException(code: 'channel_lost');
        });
    final receipt = await VideoPublicationBridge(
      isCurrent: () => true,
    ).publish(identity);
    expect(receipt.phase, VideoPublicationPhase.unknown);
    expect(receipt.uri, isNull);
    expect(calls, ['publishVideoPublication']);
  });
  test(
    'exact cancellation submits only the original complete request',
    () async {
      final request = VideoPublicationRequest(
        identity: identity,
        path: '/private/video-save/complete.mp4',
        displayName: 'saved.mp4',
        mimeType: 'video/mp4',
        expectedBytes: 42,
        sha256: 'c' * 64,
      );
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return receipt('cancelled');
          });
      final cancelled = await VideoPublicationBridge(
        isCurrent: () => true,
      ).cancelExact(request);
      expect(cancelled.phase, VideoPublicationPhase.cancelled);
      expect(calls.single.method, 'cancelExactVideoPublication');
      expect(calls.single.arguments, request.toPrivateJson());
    },
  );
  test('readback recovers exact published URI without publishing', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          expect(call.arguments, identity.toPrivateJson());
          return receipt('published', uri: uri);
        });
    final recovered = await VideoPublicationBridge(
      isCurrent: () => true,
    ).readback(identity);
    expect(recovered.isPublished, isTrue);
    expect(recovered.uri, uri);
    expect(calls, ['readVideoPublication']);
  });
  test(
    'late result cannot cross account generation and revocation is sticky',
    () async {
      var current = true;
      final completed = Completer<Object?>();
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) {
            calls++;
            return completed.future;
          });
      final bridge = VideoPublicationBridge(isCurrent: () => current);
      final result = bridge.publish(identity);
      final assertion = expectLater(
        result,
        throwsA(
          isA<VideoPublicationException>().having(
            (e) => e.code,
            'code',
            'auth_changed',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      current = false;
      completed.complete(receipt('published', uri: uri));
      await assertion;
      current = true;
      await expectLater(
        bridge.readback(identity),
        throwsA(isA<VideoPublicationException>()),
      );
      expect(calls, 1);
    },
  );
  test('stale context starts no native operation', () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls++;
          return null;
        });
    await expectLater(
      VideoPublicationBridge(isCurrent: () => false).prepare(
        VideoPublicationRequest(
          identity: identity,
          path: '/private/video-save/output.mp4',
          displayName: 'output.mp4',
          mimeType: 'video/mp4',
          expectedBytes: 5,
          sha256: 'c' * 64,
        ),
      ),
      throwsA(isA<VideoPublicationException>()),
    );
    expect(calls, 0);
  });
  test('foreign receipt and malformed protocol remain unresolved', () async {
    for (final raw in [
      {...receipt('published', uri: uri), 'bindingSha256': 'c' * 64},
      receipt('published'),
      receipt('invented', uri: uri),
      receipt('published', uri: '$uri?token=private'),
      receipt(
        'published',
        uri: 'content://media/external_primary/images/media/123',
      ),
      {...receipt('unknown')}
        ..remove('reason')
        ..['extra'] = null,
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => raw);
      final result = await VideoPublicationBridge(
        isCurrent: () => true,
      ).readback(identity);
      expect(result.phase, VideoPublicationPhase.unknown);
      expect(result.uri, isNull);
      expect(result.reason, 'protocol');
    }
  });
  test('unimplemented platform is explicit unsupported', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => throw MissingPluginException(),
        );
    await expectLater(
      VideoPublicationBridge(isCurrent: () => true).readback(identity),
      throwsA(
        isA<VideoPublicationException>().having(
          (e) => e.code,
          'code',
          'unsupported',
        ),
      ),
    );
  });
  test('Android before 10 is explicit unsupported without fallback', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'unsupported_android');
        });
    final bridge = VideoPublicationBridge(isCurrent: () => true);
    final unsupported = isA<VideoPublicationException>().having(
      (e) => e.code,
      'code',
      'unsupported',
    );
    await expectLater(bridge.stagingRoot(), throwsA(unsupported));
    await expectLater(bridge.publish(identity), throwsA(unsupported));
  });
  test(
    'acknowledgement carries only original identity and exact URI',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'ackVideoPublication');
            expect(call.arguments, {...identity.toPrivateJson(), 'uri': uri});
            return receipt('acknowledged', uri: uri);
          });
      final acknowledged = await VideoPublicationBridge(
        isCurrent: () => true,
      ).acknowledge(identity, uri);
      expect(acknowledged.phase, VideoPublicationPhase.acknowledged);
      expect(acknowledged.isPublished, isTrue);
    },
  );
  test('private complete request survives persistence with no new nonce', () {
    final request = VideoPublicationRequest(
      identity: identity,
      path: '/private/video-save/output.mkv',
      displayName: '自选.mkv',
      mimeType: 'video/x-matroska',
      sourceFolder: 'source_1',
      expectedBytes: 42,
      sha256: 'c' * 64,
    );
    final restored = VideoPublicationRequest.fromPrivateJson(
      request.toPrivateJson(),
    );
    expect(restored.toPrivateJson(), request.toPrivateJson());
    expect(
      VideoPublicationIdentity.fromPrivateJson(
        identity.toPrivateJson(),
      ).executionId,
      identity.executionId,
    );
    expect(
      () => VideoPublicationRequest.fromPrivateJson({
        ...request.toPrivateJson(),
        'cookie': 'forbidden',
      }),
      throwsFormatException,
    );
  });
  test(
    'cancellation keeps unknown state instead of claiming cleanup',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'cancelVideoPublication');
            return {...receipt('unknown'), 'reason': 'cancel_unresolved'};
          });
      final cancelled = await VideoPublicationBridge(
        isCurrent: () => true,
      ).cancel(identity);
      expect(cancelled.phase, VideoPublicationPhase.unknown);
      expect(cancelled.isPublished, isFalse);
    },
  );
}
