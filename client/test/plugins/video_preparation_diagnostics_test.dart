import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/video_playback.dart';
import 'package:wowgallery/plugins/video_playback_trace.dart';
import 'video_playback_test.dart'
    show Engine, BoundedTransport, FailingFirstPlayEngine;

void main() {
  late List<String> messages;
  late DebugPrintCallback original;
  setUp(() {
    messages = [];
    original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) messages.add(message);
    };
  });
  tearDown(() => debugPrint = original);

  for (final focusFails in [true, false]) {
    test(
      'configured start failure identifies ${focusFails ? 'focus' : 'play'} and reopening',
      () async {
        final transports = <BoundedTransport>[];
        var failures = 0;
        final player = VideoPlaybackController(
          pool: VideoPlaybackPool(),
          reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
          open: (_, __) async {
            final transport = BoundedTransport();
            transports.add(transport);
            return transport;
          },
          engine: (_) => !focusFails && failures++ == 0
              ? FailingFirstPlayEngine([])
              : Engine([]),
          focus: () async {
            if (focusFails && failures++ == 0) {
              throw PlatformException(
                code: 'error',
                message: 'private.invalid do-not-log',
                stacktrace: 'java.lang.SecurityException do-not-log',
              );
            }
            return true;
          },
        );
        addTearDown(player.dispose);
        await player.start();
        expect(player.error, isNotNull);
        expect(player.engine, isNull);
        expect(transports, hasLength(1));
        expect(transports.single.isClosed, isTrue);
        await player.start();
        expect(transports, hasLength(2));
        expect(player.value!.isPlaying, isTrue);
        if (VideoPlaybackTrace.enabled) {
          expect(
            messages.any(
              (line) =>
                  line.contains('phase=command_failed') &&
                  line.contains('stage=${focusFails ? 'focus' : 'play'}') &&
                  line.contains('kind=${focusFails ? 'platform' : 'state'}'),
            ),
            isTrue,
          );
          expect(
            messages.any(
              (line) =>
                  line.contains('phase=release') &&
                  line.contains('kind=load_failed'),
            ),
            isTrue,
          );
          if (focusFails) {
            expect(
              messages.any((line) => line.contains('cause=security')),
              isTrue,
            );
          }
        } else {
          expect(messages, isEmpty);
        }
        expect(messages.join('\n'), isNot(contains('do-not-log')));
        expect(messages.join('\n'), isNot(contains('private.invalid')));
      },
    );
  }

  test(
    'normal preparation and start keep the same transport and buffer',
    () async {
      var opens = 0;
      final transport = BoundedTransport();
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          opens++;
          return transport;
        },
        engine: (_) => Engine([]),
        focus: () async => true,
      );
      addTearDown(player.dispose);
      await player.prepare();
      final engine = player.engine;
      expect(transport.preloading, isTrue);
      await player.start();
      expect(player.engine, same(engine));
      expect(opens, 1);
      expect(transport.isClosed, isFalse);
      expect(transport.preloading, isFalse);
      expect(player.value!.isPlaying, isTrue);
    },
  );

  test(
    'background cancellation while focus is pending identifies the caller',
    () async {
      final waiting = Completer<bool>();
      final reached = Completer<void>();
      final transport = BoundedTransport();
      final player = VideoPlaybackController(
        pool: VideoPlaybackPool(),
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async => transport,
        engine: (_) => Engine([]),
        focus: () {
          reached.complete();
          return waiting.future;
        },
      );
      addTearDown(player.dispose);
      final starting = player.start();
      await reached.future;
      await player.pause(reason: VideoStopReason.background);
      await starting;
      waiting.complete(true);
      expect(player.engine, isNull);
      expect(transport.isClosed, isTrue);
      if (VideoPlaybackTrace.enabled) {
        expect(
          messages.any(
            (line) =>
                line.contains('phase=stop') && line.contains('kind=background'),
          ),
          isTrue,
        );
        expect(
          messages.any(
            (line) =>
                line.contains('phase=command_failed') &&
                line.contains('stage=focus') &&
                line.contains('kind=plugin'),
          ),
          isTrue,
        );
        expect(
          messages.any(
            (line) => line.contains('phase=failed') && line.contains('count=1'),
          ),
          isTrue,
        );
      }
    },
  );

  test(
    'pool takeover identifies release independently of network errors',
    () async {
      final pool = VideoPlaybackPool();
      final transports = <BoundedTransport>[];
      VideoPlaybackController create() => VideoPlaybackController(
        pool: pool,
        reference: AssetRef(WorkRef('sample.one', 'work'), 'video'),
        open: (_, __) async {
          final transport = BoundedTransport();
          transports.add(transport);
          return transport;
        },
        engine: (_) => Engine([]),
      );
      final first = create(), second = create();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      await first.prepare();
      await second.prepare();
      expect(transports.first.isClosed, isTrue);
      expect(transports.last.isClosed, isFalse);
      if (VideoPlaybackTrace.enabled) {
        expect(
          messages.any(
            (line) =>
                line.contains('phase=release') &&
                line.contains('kind=pool_replaced'),
          ),
          isTrue,
        );
      }
    },
  );
}
