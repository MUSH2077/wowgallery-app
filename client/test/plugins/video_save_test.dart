import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/library/public_snapshot.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import '../features/source_host_test.dart' show fixture;
import 'source_downloads_test.dart' show PausedQueue;

class DelayedStore extends SourceDownloadStore {
  DelayedStore(super.preferences);
  final started = Completer<void>(), release = Completer<void>();
  bool first = true;
  bool fail = false;
  @override
  Future<void> save(List<SourceDownload> tasks) async {
    if (first) {
      first = false;
      started.complete();
      await release.future;
      if (fail) throw StateError('No space');
    }
    await super.save(tasks);
  }
}

void main() {
  test('pending video cannot start before a failed durable addition', () async {
    final registry = await fixture();
    final store = DelayedStore(registry.store.preferences)..fail = true;
    final queue = SourceDownloadQueue(registry, store);
    addTearDown(queue.dispose);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'p',
      'assets': [
        {
          'id': 'v',
          'mediaKind': 'video',
          'mimeType': 'video/mp4',
          'variants': [
            {
              'id': 'original',
              'mimeType': 'video/mp4',
              'purposes': ['download'],
            },
          ],
        },
      ],
    });
    final adding = queue.enqueueVideo(work, 'v', 'original');
    final assertion = expectLater(adding, throwsStateError);
    await store.started.future;
    await queue.pump();
    expect(queue.value.single.status, 'queued');
    store.release.complete();
    await assertion;
    expect(queue.value, isEmpty);
    expect(registry.calls, isNot(contains('resolveMedia')));
  });
  test(
    'pending writes preserve concurrent additions, duplicate checks and status',
    () async {
      final registry = await fixture();
      final store = DelayedStore(registry.store.preferences);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'concurrent',
        'assets': [
          {
            'id': 'v',
            'mediaKind': 'video',
            'mimeType': 'video/mp4',
            'variants': [
              for (final id in ['low', 'high'])
                {
                  'id': id,
                  'mimeType': 'video/mp4',
                  'purposes': ['download'],
                },
            ],
          },
        ],
      });
      final first = queue.enqueueVideo(work, 'v', 'low');
      await store.started.future;
      final second = queue.enqueueVideo(work, 'v', 'high');
      final duplicate = queue.enqueueVideo(work, 'v', 'low');
      final cancel = queue.action(queue.value.first.id, 'cancel');
      store.release.complete();
      await Future.wait([first, second, duplicate, cancel]);
      expect(queue.value.length, 2);
      expect(queue.value.first.status, 'cancelled');
      expect(store.load().map((t) => t.ref.variantId), ['low', 'high']);
      expect(store.load().first.status, 'cancelled');
    },
  );
  for (final (extension, mime) in [
    ('mp4', 'video/mp4'),
    ('webm', 'video/webm'),
    ('mkv', 'video/x-matroska'),
  ]) {
    test(
      'video snapshot and explicit $extension save preserve versions without transport data or interactions',
      () async {
        final registry = await fixture();
        await registry.store.save(
          registry.store
              .find('sample.one')
              .copyWith(
                config: {
                  'bookmarkAfterDownload': true,
                  'followAfterBookmark': true,
                },
              ),
        );
        final work = SourceWork.fromJson('sample.one', {
          'id': 'post',
          'assets': [
            {
              'id': 'video',
              'mediaKind': 'video',
              'mimeType': mime,
              'durationMs': 4000,
              'hasAudio': false,
              'loop': true,
              'variants': [
                {
                  'id': 'low',
                  'mimeType': mime,
                  'purposes': ['playback', 'download'],
                  'bitRate': 256000,
                  'resource': {
                    'locator': 'https://private.test/video?token=secret',
                    'headers': {'Cookie': 'secret'},
                  },
                },
              ],
            },
          ],
        });
        final snapshot = workSnapshot(work);
        expect(jsonMaps(snapshot['assets']).single['durationMs'], 4000);
        expect(
          jsonMaps(
            jsonMaps(snapshot['assets']).single['variants'],
          ).single['id'],
          'low',
        );
        expect(jsonEncode(snapshot), isNot(contains('secret')));
        expect(jsonEncode(snapshot), isNot(contains('private.test')));
        final queue = PausedQueue(
          registry,
          SourceDownloadStore(registry.store.preferences),
        );
        await queue.enqueueVideo(work, 'video', 'low');
        expect(queue.value.single.ref.variantId, 'low');
        expect(queue.value.single.fileName, endsWith('.$extension'));
        expect(
          SourceDownload.fromJson(queue.value.single.toJson()).ref.variantId,
          'low',
        );
        expect(registry.calls, isNot(contains('favorite')));
        expect(registry.calls, isNot(contains('follow')));
        await queue.enqueueVideo(work, 'video', 'low');
        expect(queue.value.length, 1);
        queue.dispose();
      },
    );
  }
}
