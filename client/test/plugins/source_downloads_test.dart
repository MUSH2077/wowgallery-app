import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import '../features/source_host_test.dart' show fixture, DownloadFixture;
import 'package:wowgallery/plugins/source_downloads.dart';

class PausedQueue extends SourceDownloadQueue {
  PausedQueue(super.registry, super.persistence);
  @override
  Future<void> pump() async {}
}

void main() {
  for (final (index, unsafe) in [
    'https://media.example/private?token=secret',
    'https:private',
    'content://media/private',
    'content:private',
    'file:private',
    'data:private',
    'blob:private',
    'javascript:private',
    'HTTPS:private',
    'smb:private',
    'webdav:private',
    'photo:private',
    'media:private',
    'documents:private',
    'C:private',
    r'C:\private',
    '../private',
    'video:BV%2Fprivate',
    'video:private?token=secret',
    'video:private#secret',
    'video:private@account',
    'video:\nprivate',
    'video:',
    ':private',
    'video::private',
    'x' * 4097,
  ].indexed) {
    test('unsafe reference tokens remain excluded (case $index)', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceDownloadStore(await SharedPreferences.getInstance());
      SourceDownload row(AssetRef ref) => SourceDownload(
        id: 'task',
        ref: ref,
        fileName: 'saved.mp4',
        mimeType: 'video/mp4',
      );
      final tasks = [
        row(AssetRef(WorkRef('source.one', unsafe), 'part:123')),
        row(
          AssetRef(const WorkRef('source.one', 'video:BV1h5QaY5EaH'), unsafe),
        ),
        row(
          AssetRef(
            const WorkRef('source.one', 'video:BV1h5QaY5EaH'),
            'part:123',
            variantId: unsafe,
          ),
        ),
        row(AssetRef(WorkRef(unsafe, 'video:BV1h5QaY5EaH'), 'part:123')),
        row(
          AssetRef(
            const WorkRef('source.one', 'video:BV1h5QaY5EaH'),
            'part:123',
            quality: unsafe,
          ),
        ),
      ];
      expect(store.exportRecords(tasks), isEmpty);
    });
  }
  test(
    'ordinary image references and multi-token variant IDs remain exportable',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceDownloadStore(await SharedPreferences.getInstance());
      final tasks = [
        const SourceDownload(
          id: 'legacy',
          ref: AssetRef(WorkRef('source.one', '123'), 'image_1'),
          fileName: 'image.jpg',
          mimeType: 'image/jpeg',
        ),
        const SourceDownload(
          id: 'video',
          ref: AssetRef(
            WorkRef('source.one', 'video:BV1h5QaY5EaH'),
            'part:123',
            variantId: 'dash:v80-avc1.640028:a30280-mp4a.40.2',
          ),
          fileName: 'saved.mkv',
          mimeType: 'video/x-matroska',
        ),
      ];
      expect(
        store
            .exportRecords(tasks)
            .map(SourceDownload.fromJson)
            .map((t) => t.ref.toJson()),
        tasks.map((t) => t.ref.toJson()),
      );
    },
  );
  test(
    'download exports retain typed works and exact stable media selections',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = SourceDownloadStore(await SharedPreferences.getInstance());
      final tasks = [
        for (final work in [
          'video:BV1h5QaY5EaH',
          'episode:9007199254740993',
          '123',
        ])
          SourceDownload(
            id: 'task-$work',
            ref: AssetRef(
              WorkRef('source.one', work),
              'part:9007199254740995',
              variantId: 'v80-avc1.640028',
              quality: 'original',
            ),
            fileName: 'saved.mp4',
            mimeType: 'video/mp4',
            status: 'completed',
            localUri: 'content://media/private',
            error: 'private-error',
            errorDetails: {'token': 'private-error-context'},
          ),
      ];
      final exported = store.exportRecords(tasks);
      expect(exported, hasLength(3));
      expect(
        exported.map(SourceDownload.fromJson).map((t) => t.ref.toJson()),
        tasks.map((t) => t.ref.toJson()),
      );
      final text = jsonEncode(exported);
      for (final secret in [
        'content://',
        'private-error',
        'private-error-context',
      ]) {
        expect(text, isNot(contains(secret)));
      }
    },
  );
  test(
    'withdrawn queued formats pause without resolving or deleting files',
    () async {
      final registry = DownloadFixture((await fixture()).store);
      final store = SourceDownloadStore(registry.store.preferences);
      final tasks = [
        for (final entry in {
          'book.txt': 'text/plain',
          'book.epub': 'application/epub+zip',
          'comic.cbz': 'application/vnd.comicbook+zip',
          'comic.zip': 'application/zip',
          'track.mp3': 'audio/mpeg',
          'unknown.bin': 'application/octet-stream',
        }.entries)
          SourceDownload(
            id: entry.key,
            ref: AssetRef(WorkRef('sample.one', 'work'), entry.key),
            fileName: entry.key,
            mimeType: entry.value,
          ),
        const SourceDownload(
          id: 'saved',
          ref: AssetRef(WorkRef('sample.one', 'old-book'), 'book'),
          fileName: 'saved.epub',
          mimeType: 'application/epub+zip',
          status: 'completed',
          localUri: 'content://documents/saved.epub',
        ),
      ];
      await store.save(tasks);
      final queue = SourceDownloadQueue(registry, store);
      addTearDown(queue.dispose);
      await queue.pump();
      expect(registry.attempts, 0);
      final saved = store.load();
      expect(saved.take(6).map((t) => t.status), everyElement('paused'));
      expect(saved.take(6).map((t) => t.error), everyElement(contains('格式')));
      expect(
        saved.map((t) => t.ref.toJson()),
        tasks.map((t) => t.ref.toJson()),
      );
      expect(saved.last.localUri, 'content://documents/saved.epub');
      expect(saved.last.status, 'completed');
    },
  );
  test(
    'local bulk download actions only alter the selected source instance',
    () async {
      final registry = await fixture();
      final store = SourceDownloadStore(registry.store.preferences);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      queue.value = [
        for (final instance in ['sample.one', 'sample.two'])
          for (final status in ['failed', 'completed', 'paused'])
            SourceDownload(
              id: '$instance-$status',
              ref: AssetRef(WorkRef(instance, 'work'), status),
              fileName: '$status.png',
              mimeType: 'image/png',
              status: status,
            ),
      ];
      await queue.retryFailed(instanceId: 'sample.one');
      await queue.clearCompleted(instanceId: 'sample.one');
      expect(
        store
            .load()
            .where((t) => t.ref.work.instanceId == 'sample.one')
            .map((t) => t.status),
        ['queued', 'paused'],
      );
      expect(
        store
            .load()
            .where((t) => t.ref.work.instanceId == 'sample.two')
            .map((t) => t.status),
        ['failed', 'completed', 'paused'],
      );
    },
  );
  test(
    'selected pages keep original numbering; GIF and ZIP are independent references',
    () async {
      final registry = await fixture();
      final store = SourceDownloadStore(registry.store.preferences);
      final queue = PausedQueue(registry, store);
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [
          for (var i = 0; i < 3; i++)
            {
              'id': 'page-$i',
              'mimeType': 'image/png',
              'originalUrl': 'https://secret.test/path',
            },
        ],
      });
      await queue.enqueue(work, assetIds: {'page-1'});
      expect(queue.value.single.ref.id, 'page-1');
      expect(queue.value.single.fileName, 'sample_work_2.png');
      expect(
        store.preferences.getString(SourceDownloadStore.key),
        isNot(contains('secret.test')),
      );
      final animation = SourceWork.fromJson('sample.one', {
        'id': 'animated',
        'animation': {'assetId': 'frames'},
        'assets': [],
      });
      await queue.enqueue(animation, format: 'gif');
      await queue.enqueue(animation);
      expect(queue.value.map((task) => task.format), [
        'original',
        'gif',
        'original',
      ]);
      expect(
        queue.value.skip(1).map((task) => task.ref.quality),
        everyElement('animation'),
      );
      expect(store.load().map((task) => task.format), [
        'original',
        'gif',
        'original',
      ]);
      queue.value = [
        queue.value[0].update(status: 'failed'),
        queue.value[1].update(status: 'completed'),
        queue.value[2].update(status: 'paused'),
      ];
      await queue.retryFailed();
      expect(queue.value.map((task) => task.status), [
        'queued',
        'completed',
        'paused',
      ]);
      await queue.clearCompleted();
      expect(store.load().map((task) => task.status), ['queued', 'paused']);
    },
  );

  test(
    'legacy queue migrates references once and erases cached credentials',
    () async {
      SharedPreferences.setMockInitialValues({
        'wowgallery_download_tasks_v1': jsonEncode([
          {
            'id': 'one',
            'source': 'fixture',
            'workId': '9',
            'assetId': '9-0',
            'fileName': 'image.jpg',
            'status': 'running',
            'url': 'https://cdn.example/private?token=expired',
            'headers': {'Cookie': 'sensitive'},
          },
        ]),
      });
      final prefs = await SharedPreferences.getInstance();
      final store = SourceDownloadStore(prefs);
      await store.migrate();
      await store.migrate();
      expect(store.load().single.ref.work.instanceId, 'fixture.default');
      expect(store.load().single.status, 'paused');
      expect(
        prefs.getString(SourceDownloadStore.key),
        isNot(contains('sensitive')),
      );
      expect(prefs.containsKey('wowgallery_download_tasks_v1'), isFalse);
    },
  );
}
