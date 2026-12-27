import 'dart:async';
import 'package:wowgallery/shared/widgets/wow_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/features/source_host/gallery_sequence.dart';
import '../support/isolated/features/source_host/gallery_sequence_notice.dart';
import 'package:wowgallery/plugins/gallery_continuation.dart';

void main() {
  test(
    'filtered and duplicate pages pause after three calls without exhausting',
    () async {
      var calls = 0;
      final current = const WorkRef('source', '1');
      final sequence = GalleryWorkSequence(
        'source',
        [current],
        isAllowed: (ref) => ref.id == '1',
        hasMore: () => true,
        loadMore: () async => [current, WorkRef('source', '${++calls + 1}')],
      );
      expect(await sequence.move(current, 1), isNull);
      expect(calls, 3);
      expect(sequence.status.state, GalleryContinuationState.paused);
      expect(sequence.exhausted, false);
      expect(await sequence.move(current, 1), isNull);
      expect(calls, 3);
      await sequence.retryContinuation();
      await sequence.move(current, 1);
      expect(calls, 6);
    },
  );
  test(
    'a last-page response ends normally and a real failure keeps the snapshot',
    () async {
      final current = const WorkRef('source', '1');
      final ended = GalleryWorkSequence(
        'source',
        [current],
        loadMore: () async => [],
        hasMore: () => false,
      );
      expect(await ended.move(current, 1), isNull);
      expect(ended.status.state, GalleryContinuationState.ended);
      var fail = true;
      final failed = GalleryWorkSequence(
        'source',
        [current],
        loadMore: () async {
          if (fail) throw const FormatException('network unavailable');
          return [const WorkRef('source', '2')];
        },
      );
      expect(await failed.move(current, 1), isNull);
      expect(failed.status.state, GalleryContinuationState.failed);
      expect(failed.refs.single, current);
      fail = false;
      await failed.retryContinuation();
      expect((await failed.move(current, 1))!.id, '2');
    },
  );
  test('concurrent next navigation shares one request', () async {
    var calls = 0;
    final gate = Completer<List<WorkRef>>();
    final current = const WorkRef('source', '1');
    var state = GalleryContinuationState.ready;
    final sequence = GalleryWorkSequence.mixed(
      [current],
      continuation: () => GalleryContinuation(state),
      loadMore: () {
        calls++;
        return gate.future;
      },
    );
    final a = sequence.move(current, 1), b = sequence.move(current, 1);
    state = GalleryContinuationState.ended;
    gate.complete([const WorkRef('source', '2')]);
    expect((await a)!.id, '2');
    expect((await b)!.id, '2');
    expect(calls, 1);
    expect(sequence.refs, hasLength(2));
  });
  for (final state in [
    GalleryContinuationState.paused,
    GalleryContinuationState.failed,
  ]) {
    testWidgets(
      '$state shows a targeted retry while retaining current content',
      (tester) async {
        var resumes = 0, moves = 0;
        final sequence = GalleryWorkSequence.mixed(
          [const WorkRef('source', '1')],
          continuation: () => GalleryContinuation(
            state,
            error: const FormatException('network unavailable'),
          ),
          resume: () async {
            resumes++;
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    const Text('current work'),
                    TextButton(
                      onPressed: () => showGallerySequenceBoundary(
                        context,
                        sequence,
                        forward: true,
                        retry: () async {
                          moves++;
                        },
                      ),
                      child: const Text('next'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('next'));
        await tester.pumpAndSettle();
        expect(find.text('current work'), findsOneWidget);
        if (state == GalleryContinuationState.paused) {
          expect(find.textContaining('暂时没有'), findsOneWidget);
        } else {
          expect(find.textContaining('network unavailable'), findsOneWidget);
        }
        await tester.tap(find.byType(WowToastAction));
        await tester.pumpAndSettle();
        expect(resumes, 1);
        expect(moves, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
