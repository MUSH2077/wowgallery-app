import 'dart:io';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/source_capability_policy.dart';
import 'package:wowgallery/plugins/source_downloads.dart';
import 'package:wowgallery/plugins/platform_bridge.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import '../features/source_host_test.dart' show fixture, FixtureRegistry;
import 'source_downloads_test.dart' show PausedQueue;

class _LinkageRegistry extends FixtureRegistry {
  _LinkageRegistry(super.store);
  final entered = Completer<void>(), release = Completer<void>();
  @override
  Future<Map<String, dynamic>> call(
    String id,
    String operation,
    Map<String, dynamic> parameters, {
    PluginCancellation? cancellation,
  }) async {
    calls.add(operation);
    if (operation == 'favorite') {
      entered.complete();
      await release.future;
    }
    return {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['readOnly', 'remote_write', 'favorite', 'follow']) {
    test('download skips blocked $mode effects before describe', () async {
      final registry = await fixture();
      const id = 'sample.one';
      await registry.store.save(
        registry.store
            .find(id)
            .copyWith(
              config: const {
                'bookmarkAfterDownload': true,
                'followAfterBookmark': true,
              },
            ),
      );
      await registry.capabilityPolicies.setPolicy(
        id,
        SourceCapabilityPolicy(
          readOnly: mode == 'readOnly',
          disabledDomains: {if (mode == 'remote_write') mode},
          disabledOperations: {
            if (mode == 'favorite' || mode == 'follow') mode,
          },
        ),
      );
      expect(registry.cachedDescription(id), isNull);
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson(id, {
        'id': 'work',
        'creator': {'id': 'author'},
        'assets': [
          {'id': 'image', 'mimeType': 'image/jpeg'},
        ],
      });
      expect((await queue.enqueue(work)).added, 1);
      expect(registry.calls, mode == 'follow' ? ['favorite'] : isEmpty);
    });
  }

  test(
    'unchecked destinations do not perform bookmark or follow linkages',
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
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'creator': {'id': 'author'},
        'assets': [
          {'id': 'image', 'mimeType': 'image/jpeg'},
        ],
      });
      queue.value = [
        SourceDownload(
          id: 'old',
          ref: AssetRef(work.ref, 'image'),
          fileName: 'old.jpg',
          mimeType: 'image/jpeg',
          status: 'completed',
        ),
      ];
      expect((await queue.enqueue(work)).unavailable, 1);
      expect(registry.calls, isEmpty);
    },
  );

  test(
    'pending linkage reserves duplicates and rejects follow after context changes',
    () async {
      final registry = _LinkageRegistry((await fixture()).store);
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
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'creator': {'id': 'author'},
        'assets': [
          {'id': 'image', 'mimeType': 'image/jpeg'},
        ],
      });
      final first = expectLater(queue.enqueue(work), throwsA(anything));
      await registry.entered.future;
      expect((await queue.enqueue(work)).queued, 1);
      expect(registry.calls, ['favorite']);
      await registry.store.save(
        registry.store.find('sample.one').copyWith(config: {'changed': true}),
      );
      registry.release.complete();
      await first;
      expect(registry.calls, ['favorite']);
      expect(queue.value, isEmpty);
    },
  );
  test(
    'video variants and animation formats remain independent on resave',
    () async {
      final registry = await fixture();
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      final work = SourceWork.fromJson('sample.one', {
        'id': 'video',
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
      queue.value = [
        SourceDownload(
          id: 'old',
          ref: AssetRef(work.ref, 'v', variantId: 'low'),
          fileName: 'old.mp4',
          mimeType: 'video/mp4',
          status: 'completed',
        ),
      ];
      expect((await queue.enqueueVideo(work, 'v', 'low')).unavailable, 1);
      expect((await queue.enqueueVideo(work, 'v', 'high')).added, 1);
      expect(
        (await queue.enqueueVideo(
          work,
          'v',
          'low',
          resaveUnavailable: true,
        )).added,
        1,
      );
      expect((await queue.enqueueVideo(work, 'v', 'high')).queued, 1);
      final animated = SourceWork.fromJson('sample.one', {
        'id': 'animation',
        'assets': [
          {'id': 'cover', 'mimeType': 'image/jpeg'},
        ],
        'animation': {'assetId': 'frames', 'frames': []},
      });
      expect((await queue.enqueue(animated, format: 'gif')).added, 1);
      expect((await queue.enqueue(animated, format: 'original')).added, 1);
      expect((await queue.enqueue(animated, format: 'gif')).queued, 1);
    },
  );
  test('available saved file and queued task report actual skips', () async {
    final registry = await fixture();
    final root = await Directory.systemTemp.createTemp('resave-readable-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File('${root.path}/kept.jpg').writeAsBytes([1, 2, 3]);
    final work = SourceWork.fromJson('sample.one', {
      'id': 'work',
      'assets': [
        {'id': 'image', 'mimeType': 'image/jpeg'},
        {'id': 'other', 'mimeType': 'image/jpeg'},
      ],
    });
    final queue = PausedQueue(
      registry,
      SourceDownloadStore(registry.store.preferences),
    );
    addTearDown(queue.dispose);
    queue.value = [
      SourceDownload(
        id: 'old',
        ref: const AssetRef(WorkRef('sample.one', 'work'), 'image'),
        fileName: 'old.jpg',
        mimeType: 'image/jpeg',
        status: 'completed',
        localUri: file.uri.toString(),
      ),
      const SourceDownload(
        id: 'queued',
        ref: AssetRef(WorkRef('sample.one', 'work'), 'other'),
        fileName: 'other.jpg',
        mimeType: 'image/jpeg',
      ),
    ];
    final result = await queue.enqueue(work);
    expect(result.added, 0);
    expect(result.saved, 1);
    expect(result.queued, 1);
    expect(await file.readAsBytes(), [1, 2, 3]);
    expect(queue.value, hasLength(2));
  });

  test(
    'content URI missing and unavailable are distinct; retry requires intent',
    () async {
      final registry = await fixture();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        sourcePlatformChannel,
        (call) async => call.method == 'savedMediaStates'
            ? {
                'content://media/available': 'available',
                'content://media/missing': 'missing',
                'content://media/unavailable': 'unavailable',
              }
            : <String>[],
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(sourcePlatformChannel, null),
      );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [
          for (final id in ['available', 'missing', 'unavailable'])
            {'id': id, 'mimeType': 'image/jpeg'},
        ],
      });
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      queue.value = [
        for (final id in ['available', 'missing', 'unavailable'])
          SourceDownload(
            id: id,
            ref: AssetRef(const WorkRef('sample.one', 'work'), id),
            fileName: '$id.jpg',
            mimeType: 'image/jpeg',
            status: 'completed',
            localUri: 'content://media/$id',
          ),
      ];
      final result = await queue.enqueue(work);
      expect(result.added, 1);
      expect(result.saved, 1);
      expect(result.unavailable, 1);
      expect(queue.value, hasLength(4));
      final confirmed = await queue.enqueue(work, resaveUnavailable: true);
      expect(confirmed.added, 1);
      expect(confirmed.queued, 1);
      expect(confirmed.saved, 1);
      expect(queue.value, hasLength(5));
    },
  );

  test(
    'source change during local inventory rejects the stale enqueue',
    () async {
      final registry = await fixture();
      final entered = Completer<void>(), release = Completer<void>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sourcePlatformChannel, (call) async {
        if (call.method != 'savedMediaStates') return <String>[];
        entered.complete();
        await release.future;
        return {'content://media/missing': 'missing'};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(sourcePlatformChannel, null),
      );
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [
          {'id': 'image', 'mimeType': 'image/jpeg'},
        ],
      });
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      queue.value = [
        SourceDownload(
          id: 'old',
          ref: AssetRef(work.ref, 'image'),
          fileName: 'old.jpg',
          mimeType: 'image/jpeg',
          status: 'completed',
          localUri: 'content://media/missing',
        ),
      ];
      final saving = expectLater(queue.enqueue(work), throwsA(anything));
      await entered.future;
      await registry.store.save(
        registry.store.find('sample.one').copyWith(config: {'changed': true}),
      );
      release.complete();
      await saving;
      expect(queue.value, hasLength(1));
    },
  );
  test(
    'deleted saved file can be saved again without clearing its record',
    () async {
      final registry = await fixture();
      final root = await Directory.systemTemp.createTemp('resave-');
      addTearDown(() => root.delete(recursive: true));
      final work = SourceWork.fromJson('sample.one', {
        'id': 'work',
        'assets': [
          {'id': 'image', 'mimeType': 'image/jpeg'},
        ],
      });
      final queue = PausedQueue(
        registry,
        SourceDownloadStore(registry.store.preferences),
      );
      addTearDown(queue.dispose);
      queue.value = [
        SourceDownload(
          id: 'old',
          ref: AssetRef(work.ref, 'image'),
          fileName: 'old.jpg',
          mimeType: 'image/jpeg',
          status: 'completed',
          localUri: File('${root.path}/deleted.jpg').uri.toString(),
        ),
      ];
      await queue.enqueue(work);
      expect(queue.value, hasLength(2));
      expect(queue.value.first.id, 'old');
      expect(queue.value.last.status, 'queued');
    },
  );
}
