import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/host_bridge.dart';
import 'package:wowgallery/plugins/source_store.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import 'image_search_codec_test.dart' as codec;
import 'image_search_role_test.dart' show manifest;
import 'media_work_session_test.dart' as media;
import 'image_search_registry_test.dart' as upload;

class ControlledSearch {
  ControlledSearch(this.id, this.cancel);
  final String id;
  final PluginCancellation cancel;
  final done = Completer<SourceImageSearchPage>();
}

class ThumbnailPeer implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final waiting = <Completer<void>>[];
  bool hold = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelled,
  ) async {
    requests.add(options);
    expect(stream, isNull);
    if (hold) {
      final gate = Completer<void>();
      waiting.add(gate);
      await Future.any([gate.future, cancelled ?? Completer<void>().future]);
    }
    return ResponseBody.fromBytes(
      img.encodePng(img.Image(width: 1, height: 1)),
      200,
      headers: {
        'content-type': ['image/png'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class ControlledRegistry extends SourceRegistry {
  ControlledRegistry(super.store, super.packages, super.bridge, super.platform)
    : super(useHostPersistence: false);
  final calls = <ControlledSearch>[];
  final _consumers = <ControlledSearch>[];
  final arrivalGates = <String, Completer<void>>{};
  final changes = StreamController<void>.broadcast(sync: true);
  @override
  Future<SourceImageSearchPage> searchPreparedImage(
    String serviceId,
    MediaWorkSession input, {
    required ({String mimeType, int width, int height}) encoding,
    PluginCancellation? cancellation,
  }) async {
    final call = ControlledSearch(serviceId, cancellation!);
    _consumers.add(call);
    if (arrivalGates[serviceId] case final gate?) await gate.future;
    calls.add(call);
    changes.add(null);
    // Intentionally ignore cancellation until the controlled peer settles.
    return call.done.future;
  }

  ControlledSearch singleCall(String id) =>
      calls.singleWhere((call) => call.id == id);

  @override
  Future<SourceImageSearchPage> nextImageSearchPage(
    String serviceId,
    MediaWorkSession input,
    SourceImageSearchPage previous, {
    PluginCancellation? cancellation,
  }) => searchPreparedImage(
    serviceId,
    input,
    encoding: (mimeType: 'image/png', width: 1, height: 1),
    cancellation: cancellation,
  );

  void finishConsumers() {
    // Include held arrivals, so an assertion failure cannot strand close().
    for (final gate in arrivalGates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    for (final call in _consumers) {
      if (!call.done.isCompleted) call.done.complete(page(hit: false));
    }
  }

  Future<void> reached(int count) async {
    if (calls.length >= count) return;
    await changes.stream
        .firstWhere((_) => calls.length >= count)
        .timeout(const Duration(seconds: 5));
  }
}

SourceImageSearchPage page({
  int? retry,
  bool hit = true,
  num? score,
  int? assetPage = 2,
  String? cursor,
}) => SourceImageSearchPage.fromJson({
  'candidates': [
    if (hit)
      {
        'id': 'hit',
        'sourceUrl': 'https://public.example/work/42',
        if (assetPage != null) 'page': assetPage,
        if (score != null) 'score': {'value': score, 'label': 'engine raw'},
      },
  ],
  if (retry != null) 'retryAfterMs': retry,
  if (cursor != null) 'cursor': cursor,
});

class Fixture {
  Fixture(this.registry, this.work);
  final ControlledRegistry registry;
  final SourceWork work;
  Duration time = Duration.zero;
  File? currentCopy;
  Duration _readClock() => time;
  late final Duration Function() clock = _readClock;
  Future<T> use<T>(Future<T> Function(ImageSearchController) action) async {
    final input = MediaWorkSession(
      registry,
      work,
      asset: AssetRef(work.ref, 'page-1'),
      page: 1,
      purpose: MediaWorkPurpose.imageSearch,
      maxBytes: 1024 * 1024,
      totalBytes: 3 * 1024 * 1024,
    );
    try {
      return await input.use((file, _, _) async {
        currentCopy = file;
        await file.writeAsBytes(img.encodePng(codec.quadrants()));
        final receipt = await registry.prepareImageSearchImage(
          input,
          codec.limits(),
        );
        return ImageSearchController.run(registry, input, receipt, (
          controller,
        ) async {
          try {
            return await action(controller);
          } finally {
            registry.finishConsumers();
          }
        }, clock: clock);
      });
    } finally {
      await input.close();
    }
  }
}

class SecureWriteGate {
  final entered = Completer<void>(), release = Completer<void>();
  String? instance;
}

Future<Fixture> fixture({int interval = 0, SecureWriteGate? gate}) async {
  final base = await media.fixture();
  final values = <String, String>{};
  final store = SourceStore(
    base.registry.store.preferences,
    SourceSecrets(
      read: (key) async => values[key],
      write: (key, value) async {
        if (gate?.instance case final id?) {
          if (key.startsWith('wowgallery_source:$id:')) {
            if (!gate!.entered.isCompleted) gate.entered.complete();
            await gate.release.future;
          }
        }
        values[key] = value;
      },
      delete: (key) async {
        values.remove(key);
      },
    ),
  );
  final platform = media.WorkPlatform(store, base.platform.file);
  final registry = ControlledRegistry(
    store,
    base.registry.packages,
    SourceHostBridge(
      store,
      http: base.registry.bridge.http,
      platformCall: platform.call,
    ),
    platform,
  );
  registry.packages.bundled['engine'] = SourcePackage(
    PluginManifest.fromJson({
      ...manifest(service: true),
      'id': 'engine',
      'permissions': ['upload', 'http', 'auth', 'secrets'],
      'requiredHostCapabilities': [
        'imageSearch.service',
        'imageUpload.scoped',
        'imageSearch.inlineThumbnails',
      ],
    }),
    '''
Future<dynamic> sourcePlugin(Map r) async {
 if(r['operation']=='describe') return {'operations':['imageSearch'], 'imageSearch': {
  'acceptedMimeTypes':r['config']['mimes'] ?? ['image/png'],
  'maxBytes':r['config']['maxBytes'] ?? 1048576, 'maxWidth':1024, 'maxHeight':1024,
  'minIntervalMs':r['config']['interval'] ?? 0,
  'uploadTargets':[{'origin':'https://synthetic.example','path':'/upload'}]
 }};
 if(r['operation']=='refreshAuth') {
  await hostCall('secretWrite',{'field':'accessToken','value':'synthetic-renewed'}); return {};
 }
 throw 'Unexpected synthetic operation';
}
''',
  );
  for (final id in ['a', 'b', 'c']) {
    await registry.store.save(
      SourceInstance(
        id: id,
        pluginId: 'engine',
        name: 'Service $id',
        role: SourcePluginRole.imageSearch,
        config: {'interval': interval},
      ),
    );
  }
  addTearDown(() async {
    if (gate != null && !gate.release.isCompleted) gate.release.complete();
    registry.finishConsumers();
    await registry.disposeCache();
    await registry.changes.close();
  });
  return Fixture(
    registry,
    await registry.getWork(const WorkRef('one', 'work')),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    media.root = await Directory.systemTemp.createTemp(
      'image-search-controller-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => media.root.path,
        );
  });
  tearDownAll(() async {
    final target = p.normalize(p.absolute(media.root.path));
    expect(
      p.isWithin(p.normalize(p.absolute(Directory.systemTemp.path)), target),
      isTrue,
    );
    expect(p.basename(target), startsWith('image-search-controller-'));
    await Directory(target).delete(recursive: true);
  });

  test(
    'only accepted hits can display bounded single-frame inline thumbnails',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final selected = await controller.select(['a']);
        final result = SourceImageSearchPage.fromJson({
          'candidates': [
            {
              'id': 'valid',
              'sourceUrl': 'https://public.example/1',
              'thumbnail': {
                'base64': base64Encode(
                  img.encodePng(img.Image(width: 1, height: 1)),
                ),
              },
            },
            {
              'id': 'huge',
              'sourceUrl': 'https://public.example/2',
              'thumbnail': {
                'base64': base64Encode(
                  img.encodePng(img.Image(width: 1024, height: 1024)),
                ),
              },
            },
          ],
        });
        expect(
          await controller.thumbnail('a', result.candidates.first),
          isNull,
        );
        final send = controller.submit(selected);
        await f.registry.reached(1);
        f.registry.calls.single.done.complete(result);
        await send;
        expect(
          await controller.thumbnail('a', result.candidates.first),
          isNotNull,
        );
        expect(await controller.thumbnail('a', result.candidates.last), isNull);
        expect(
          await controller.thumbnail('b', result.candidates.first),
          isNull,
        );
      });
    },
  );

  test(
    'remote thumbnail reads have no credentials and stop outside the signed domain',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final peer = ThumbnailPeer();
        f.registry.bridge.http.httpClientAdapter = peer;
        final selected = await controller.select(['a']);
        final result = SourceImageSearchPage.fromJson({
          'candidates': [
            for (final host in ['search.example', 'ungranted.example'])
              {
                'id': host,
                'sourceUrl': 'https://public.example/1',
                'thumbnail': {'url': 'https://$host/thumb.png'},
              },
          ],
        });
        final send = controller.submit(selected);
        await f.registry.reached(1);
        f.registry.calls.single.done.complete(result);
        await send;
        expect(
          await controller.thumbnail('a', result.candidates.first),
          isNotNull,
        );
        expect(await controller.thumbnail('a', result.candidates.last), isNull);
        expect(peer.requests, hasLength(1));
        final read = peer.requests.single;
        expect(read.method, 'GET');
        expect(read.followRedirects, isFalse);
        expect(
          read.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          read.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('cookie')),
        );
      });
    },
  );

  test(
    'thumbnail concurrency is two and pause settles queued consumers',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final peer = ThumbnailPeer()..hold = true;
        f.registry.bridge.http.httpClientAdapter = peer;
        final selected = await controller.select(['a']);
        final result = SourceImageSearchPage.fromJson({
          'candidates': [
            for (var i = 0; i < 5; i++)
              {
                'id': '$i',
                'sourceUrl': 'https://public.example/$i',
                'thumbnail': {'url': 'https://search.example/$i.png'},
              },
          ],
        });
        final send = controller.submit(selected);
        await f.registry.reached(1);
        f.registry.calls.single.done.complete(result);
        await send;
        final previews = [
          for (final hit in result.candidates) controller.thumbnail('a', hit),
        ];
        for (var i = 0; i < 20 && peer.requests.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(peer.requests, hasLength(2));
        await controller.pauseThumbnails();
        expect(await Future.wait(previews), everyElement(isNull));
        expect(peer.requests, hasLength(2));
        controller.resumeThumbnails();
        peer.hold = false;
        expect(
          await controller.thumbnail('a', result.candidates.first),
          isNotNull,
        );
        expect(peer.requests, hasLength(3));
      });
    },
  );

  test(
    'page failure and retry preserve earlier evidence without another initial search',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final first = controller.submit(await controller.select(['a']));
        await f.registry.reached(1);
        f.registry.calls.last.done.complete(page(cursor: 'next'));
        await first;
        final next = controller.nextPage('a');
        expect(controller.groups.single.candidates, hasLength(1));
        await f.registry.reached(2);
        f.registry.calls.last.done.completeError(
          StateError('Synthetic unavailable page'),
        );
        await next;
        expect(controller.groups.single.candidates, hasLength(1));
        final retry = controller.retry('a');
        await f.registry.reached(3);
        f.registry.calls.last.done.complete(page(score: 45));
        await retry;
        expect(controller.groups.single.candidates, hasLength(2));
        expect(controller.matches.single.evidence, hasLength(2));
        expect(controller.groups.single.result!.cursor, isNull);
      });
      await f.registry.disposeCache();
    },
  );
  test(
    'selection does not send; explicit submission is idempotent and globally bounded',
    () async {
      final f = await fixture();
      final arrivalA = f.registry.arrivalGates['a'] = Completer<void>();
      await f.use((controller) async {
        final selection = await controller.select(['a', 'b', 'c']);
        expect(selection.recipients.map((r) => r.instanceId), ['a', 'b', 'c']);
        expect(f.registry.calls, isEmpty);
        final submit = controller.submit(selection);
        final duplicate = controller.submit(selection);
        expect(identical(submit, duplicate), isTrue);
        await f.registry.reached(1);
        expect(f.registry.calls.single.id, 'b');
        expect(controller.groups.map((g) => g.recipient.instanceId), [
          'a',
          'b',
          'c',
        ]);
        expect(controller.groups.map((g) => g.status), [
          ImageSearchGroupStatus.searching,
          ImageSearchGroupStatus.searching,
          ImageSearchGroupStatus.queued,
        ]);
        arrivalA.complete();
        await f.registry.reached(2);
        // Selection/display order stays fixed even with deliberate B -> A
        // request arrival. Both slots are occupied; C still cannot start.
        expect(f.registry.calls.map((c) => c.id), ['b', 'a']);
        final requestA = f.registry.singleCall('a');
        final requestB = f.registry.singleCall('b');
        requestB.done.complete(page(score: -7));
        await f.registry.reached(3);
        expect(f.registry.calls.last.id, 'c');
        expect(controller.groups.map((g) => g.recipient.instanceId), [
          'a',
          'b',
          'c',
        ]);
        expect(controller.groups[1].result!.candidates.single.score!.value, -7);
        expect(
          controller.groups.first.status,
          ImageSearchGroupStatus.searching,
        );
        expect(controller.matches.single.evidence.single.instanceId, 'b');
        requestA.done.complete(page());
        f.registry.singleCall('c').done.complete(page(hit: false));
        await Future.wait([submit, duplicate]);
        expect(f.registry.calls, hasLength(3));
        expect(controller.groups.map((g) => g.recipient.instanceId), [
          'a',
          'b',
          'c',
        ]);
        expect(controller.groups.map((g) => g.status), [
          ImageSearchGroupStatus.success,
          ImageSearchGroupStatus.success,
          ImageSearchGroupStatus.empty,
        ]);
      });
    },
  );

  test(
    'partial failures and unknown/raw scores remain independent; exact known pages retain evidence',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final pending = controller.submit(
          await controller.select(['a', 'b', 'c']),
        );
        await f.registry.reached(2);
        f.registry.singleCall('a').done.complete(page(score: 320));
        f.registry
            .singleCall('b')
            .done
            .completeError(
              const PluginExecutionException(
                'Synthetic private response',
                code: 'challenge',
              ),
            );
        await f.registry.reached(3);
        f.registry.singleCall('c').done.complete(page());
        await pending;
        expect(controller.groups[1].errorCode, 'challenge');
        expect(controller.groups[2].result!.candidates.single.score, isNull);
        expect(controller.matches.single.evidence.map((e) => e.instanceId), [
          'a',
          'c',
        ]);
        expect(
          controller.matches.single.evidence.map((e) => e.pluginId).toSet(),
          {'engine'},
        );
        expect(controller.matches.single.evidence.first.hit.score!.value, 320);
      });
    },
  );

  test(
    'a single group retry is explicit, respects cooldown and does not repeat other services',
    () async {
      final f = await fixture(interval: 1000);
      await f.use((controller) async {
        final submit = controller.submit(await controller.select(['a', 'b']));
        await f.registry.reached(2);
        f.registry.singleCall('a').done.complete(page(retry: 3000));
        f.registry.singleCall('b').done.complete(page(hit: false));
        await submit;
        expect(controller.groups.first.status, ImageSearchGroupStatus.limited);
        final retry = controller.retry('a');
        expect(f.registry.calls, hasLength(2));
        f.time = const Duration(milliseconds: 2999);
        controller.recheck();
        expect(f.registry.calls, hasLength(2));
        f.time = const Duration(milliseconds: 3000);
        controller.recheck();
        await f.registry.reached(3);
        expect(f.registry.calls.last.id, 'a');
        f.registry.calls.last.done.complete(page());
        await retry;
        expect(controller.groups.first.attempt, 2);
        expect(controller.groups.last.attempt, 1);
      });
    },
  );

  test(
    'queued cancellation never sends; active cancellation waits for its consumer',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final pending = controller.submit(
          await controller.select(['a', 'b', 'c']),
        );
        await f.registry.reached(2);
        final queued = controller.cancel('c');
        await queued;
        final active = controller.cancel('a');
        expect(f.registry.singleCall('a').cancel.isCancelled, isTrue);
        expect(f.registry.singleCall('b').cancel.isCancelled, isFalse);
        expect(
          controller.groups.first.status,
          ImageSearchGroupStatus.cancelling,
        );
        var settled = false;
        unawaited(active.then((_) => settled = true));
        await Future<void>.delayed(Duration.zero);
        expect(settled, isFalse);
        f.registry.singleCall('a').done.complete(page());
        f.registry.singleCall('b').done.complete(page());
        await Future.wait([pending, active]);
        expect(f.registry.calls, hasLength(2));
        expect(
          controller.groups.first.status,
          ImageSearchGroupStatus.cancelled,
        );
        expect(controller.groups.last.status, ImageSearchGroupStatus.cancelled);
      });
    },
  );

  test(
    'normal source renewal notifications do not revoke the input in the secure-write window',
    () async {
      final gate = SecureWriteGate();
      final f = await fixture(gate: gate);
      await f.use((controller) async {
        final selection = await controller.select(['a']);
        gate.instance = 'one';
        final renewal = f.registry.call('one', 'refreshAuth', {});
        await gate.entered.future;
        try {
          await f.registry.store.save(
            f.registry.store.find('b').copyWith(name: 'Unrelated rename'),
          );
        } finally {
          gate.release.complete();
          await renewal;
        }
        expect(controller.groups.single.status, ImageSearchGroupStatus.idle);
        final submitted = controller.submit(selection);
        await f.registry.reached(1);
        f.registry.calls.single.done.complete(page());
        await submitted;
      });
    },
  );

  test('minimum interval begins after the prior attempt settles', () async {
    final f = await fixture(interval: 1000);
    await f.use((controller) async {
      final first = controller.submit(await controller.select(['a']));
      await f.registry.reached(1);
      f.time = const Duration(milliseconds: 1200);
      f.registry.calls.single.done.complete(page());
      await first;
      await Future<void>.delayed(Duration.zero);
      final retry = controller.retry('a');
      expect(controller.groups.single.status, ImageSearchGroupStatus.queued);
      await Future<void>.delayed(Duration.zero);
      expect(f.registry.calls, hasLength(1));
      f.time = const Duration(milliseconds: 2200);
      controller.recheck();
      await f.registry.reached(2);
      f.registry.calls.last.done.complete(page());
      await retry;
    });
  });

  test(
    'selection changed from a listener cannot send the rest of an old reviewed list',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final reviewed = await controller.select(['a', 'c']);
        Future<ImageSearchSelection>? changed;
        void listener() {
          if (changed == null &&
              controller.groups.any(
                (g) => g.status == ImageSearchGroupStatus.queued,
              )) {
            changed = controller.select(['b']);
          }
        }

        controller.addListener(listener);
        final first = controller.submit(reviewed);
        await changed;
        controller.removeListener(listener);
        await Future<void>.delayed(Duration.zero);
        expect(f.registry.calls, isEmpty);
        await first;
      });
    },
  );

  test(
    'two controllers share global slots and one slot per service instance',
    () async {
      final f = await fixture();
      await f.use((first) async {
        final a = first.submit(await first.select(['a', 'b']));
        await f.registry.reached(2);
        final firstA = f.registry.singleCall('a');
        final firstB = f.registry.singleCall('b');
        await f.use((second) async {
          final b = second.submit(await second.select(['a', 'c']));
          expect(f.registry.calls, hasLength(2));
          expect(first.groups.map((g) => g.recipient.instanceId), ['a', 'b']);
          expect(second.groups.map((g) => g.recipient.instanceId), ['a', 'c']);
          expect(
            second.groups.every(
              (g) => g.status == ImageSearchGroupStatus.queued,
            ),
            isTrue,
          );
          // A is still active: the free global slot must skip the queued A
          // from the second controller and admit C instead.
          firstB.done.complete(page());
          await f.registry.reached(3);
          expect(f.registry.calls[2].id, 'c');
          expect(firstA.done.isCompleted, isFalse);
          expect(second.groups.first.status, ImageSearchGroupStatus.queued);
          firstA.done.complete(page());
          await f.registry.reached(4);
          expect(f.registry.calls[3].id, 'a');
          f.registry.calls[2].done.complete(page());
          f.registry.calls[3].done.complete(page());
          await Future.wait([a, b]);
        });
      });
    },
  );

  test(
    'close cancels queued work and waits for active consumers before use returns',
    () async {
      final f = await fixture();
      late File copy;
      await f.use((controller) async {
        copy = f.currentCopy!;
        final submitted = controller.submit(
          await controller.select(['a', 'b', 'c']),
        );
        await f.registry.reached(2);
        var exited = false;
        controller.dispose();
        controller.dispose();
        final closing = controller.close().then((_) => exited = true);
        await Future<void>.delayed(Duration.zero);
        expect(exited, isFalse);
        expect(await copy.exists(), isTrue);
        expect(f.registry.calls.every((c) => c.cancel.isCancelled), isTrue);
        f.registry.calls[0].done.complete(page());
        f.registry.calls[1].done.complete(page());
        await Future.wait([submitted, closing]);
        expect(f.registry.calls, hasLength(2));
        expect(controller.groups, isEmpty);
        expect(controller.dispose, returnsNormally);
        expect(() => controller.retry('a'), throwsA(media.code('cancelled')));
      });
      expect(await copy.exists(), isFalse);
    },
  );

  test(
    'dispose from a notification waits for cleanup and does not dispose the notifier twice',
    () async {
      final f = await fixture();
      final reported = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reported.add;
      try {
        await f.use((controller) async {
          final selection = await controller.select(['a', 'b']);
          Future<void>? closing;
          controller.addListener(() {
            if (closing != null) return;
            controller.dispose();
            closing = controller.close();
          });
          await controller.submit(selection);
          expect(closing, isNotNull);
          await closing;
          expect(f.registry.calls, isEmpty);
          expect(controller.groups, isEmpty);
          expect(controller.dispose, returnsNormally);
        });
        expect(reported, isEmpty);
      } finally {
        FlutterError.onError = previous;
      }
    },
  );

  for (final source in [true, false]) {
    for (final change in ['account', 'config', 'activation', 'secret']) {
      test(
        '${source ? 'input' : 'service'} $change rejects queued and late results',
        () async {
          final f = await fixture();
          final exercise = f.use((controller) async {
            final pending = controller.submit(
              await controller.select(['a', 'b', 'c']),
            );
            await f.registry.reached(2);
            final id = source ? 'one' : 'a';
            switch (change) {
              case 'account':
                await f.registry.invalidateAccount(id);
              case 'config':
                await f.registry.store.save(
                  f.registry.store.find(id).copyWith(config: {'changed': true}),
                );
              case 'activation':
                await f.registry.packages.setEnabled(
                  source ? 'fixture' : 'engine',
                  false,
                );
                await f.registry.packages.setEnabled(
                  source ? 'fixture' : 'engine',
                  true,
                );
              case 'secret':
                await f.registry.store.secrets.write(
                  id,
                  'accessToken',
                  'synthetic-external',
                );
            }
            controller.recheck();
            f.registry.calls[0].done.complete(page());
            f.registry.calls[1].done.complete(page());
            if (!source && change != 'activation') {
              await f.registry.reached(3);
              f.registry.calls[2].done.complete(page());
            }
            await pending;
            if (source || change == 'activation') {
              expect(controller.matches, isEmpty);
              expect(f.registry.calls, hasLength(2));
            } else {
              expect(
                controller.groups.first.status,
                ImageSearchGroupStatus.invalidated,
              );
              expect(controller.groups.first.result, isNull);
              expect(
                controller.groups[1].status,
                ImageSearchGroupStatus.success,
              );
            }
          });
          if (source) {
            await expectLater(exercise, throwsA(media.code('auth_changed')));
          } else {
            await exercise;
          }
        },
      );
    }
  }

  test(
    'a queued service external credential change is rejected before sending',
    () async {
      final f = await fixture();
      await f.use((controller) async {
        final pending = controller.submit(
          await controller.select(['a', 'b', 'c']),
        );
        await f.registry.reached(2);
        await f.registry.store.secrets.write(
          'c',
          'accessToken',
          'synthetic-external',
        );
        f.registry.calls[0].done.complete(page());
        f.registry.calls[1].done.complete(page());
        await pending;
        expect(f.registry.calls, hasLength(2));
        expect(
          controller.groups.last.status,
          ImageSearchGroupStatus.invalidated,
        );
      });
    },
  );

  test(
    'missing pages remain separate, and input-incompatible receivers do not send',
    () async {
      final f = await fixture();
      await f.registry.store.save(
        f.registry.store
            .find('c')
            .copyWith(
              config: {
                'mimes': ['image/jpeg'],
              },
            ),
      );
      await f.use((controller) async {
        final pending = controller.submit(
          await controller.select(['a', 'b', 'c']),
        );
        await f.registry.reached(2);
        f.registry.calls[0].done.complete(page(assetPage: null));
        f.registry.calls[1].done.complete(page(assetPage: null));
        await pending;
        expect(controller.matches, hasLength(2));
        expect(controller.groups.last.errorCode, 'input_limits');
        expect(f.registry.calls, hasLength(2));
      });
    },
  );

  test('an expired receiver review cannot authorize a new selection', () async {
    final f = await fixture();
    await f.use((controller) async {
      final old = await controller.select(['a']);
      final current = await controller.select(['b']);
      expect(() => controller.submit(old), throwsA(media.code('upload_grant')));
      expect(f.registry.calls, isEmpty);
      final pending = controller.submit(current);
      await f.registry.reached(1);
      expect(f.registry.calls.single.id, 'b');
      f.registry.calls.single.done.complete(page());
      await pending;
    });
  });

  test(
    'same-context service renewal remains valid through a pending secure write',
    () async {
      final gate = SecureWriteGate();
      final f = await fixture(gate: gate);
      await f.use((controller) async {
        final selected = await controller.select(['a']);
        gate.instance = 'a';
        final renewal = f.registry.call('a', 'refreshAuth', {});
        await gate.entered.future;
        try {
          await f.registry.store.save(
            f.registry.store.find('b').copyWith(name: 'Unrelated rename'),
          );
        } finally {
          gate.release.complete();
          await renewal;
        }
        expect(controller.groups.single.status, ImageSearchGroupStatus.idle);
        final submitted = controller.submit(selected);
        await f.registry.reached(1);
        f.registry.calls.single.done.complete(page());
        await submitted;
        expect(controller.groups.single.status, ImageSearchGroupStatus.success);
      });
    },
  );

  test(
    'real Registry and interpreter send only selected instances after explicit submit',
    () async {
      final f = await fixture();
      final package = f.registry.packages.bundled['engine']!;
      f.registry.packages.bundled['engine'] = SourcePackage(
        package.manifest,
        upload.serviceScript,
      );
      final peer = upload.ServicePeer()
        ..respond = (_) async => ResponseBody.fromString(
          '{"candidates":[{"id":"hit","sourceUrl":"https://public.example/work/42","page":1}]}',
          200,
          headers: {
            'content-type': ['application/json'],
          },
        );
      final http = Dio()..httpClientAdapter = peer;
      final bridge = upload.ServiceBridge(
        f.registry.store,
        http,
        f.registry.platform.call,
      );
      final registry = SourceRegistry(
        f.registry.store,
        f.registry.packages,
        bridge,
        f.registry.platform,
        useHostPersistence: false,
      );
      addTearDown(() async {
        await registry.disposeCache();
        http.close(force: true);
      });
      final input = MediaWorkSession(
        registry,
        f.work,
        asset: AssetRef(f.work.ref, 'page-1'),
        page: 1,
        purpose: MediaWorkPurpose.imageSearch,
        maxBytes: 1024,
        totalBytes: 4096,
      );
      try {
        await input.use((file, _, _) async {
          await file.writeAsBytes(img.encodePng(codec.quadrants()));
          final prepared = await registry.prepareImageSearchImage(
            input,
            codec.limits(bytes: 1024, width: 64, height: 64),
          );
          await ImageSearchController.run(registry, input, prepared, (
            controller,
          ) async {
            final selection = await controller.select(['a', 'b']);
            expect(peer.requests, isEmpty);
            await controller.submit(selection);
            expect(peer.requests, hasLength(2));
            expect(
              controller.groups.every(
                (g) => g.status == ImageSearchGroupStatus.success,
              ),
              isTrue,
            );
            expect(
              controller.matches.single.evidence.map((e) => e.instanceId),
              ['a', 'b'],
            );
          });
        });
      } finally {
        await input.close();
      }
      expect(f.registry.calls, isEmpty);
    },
  );
}
