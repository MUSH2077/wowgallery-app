import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/features/image_search/image_search_session.dart';
import 'package:wowgallery/plugins/asset_fingerprint_cache.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/source_disposal.dart';
import 'package:wowgallery/plugins/source_registry.dart';

import '../support/fingerprint_close_fixture.dart';
import '../support/fingerprint_host_fixture.dart';
import 'image_search_codec_test.dart' as codec;
import 'image_search_registry_test.dart' show ServicePeer, serviceScript;
import 'image_search_role_test.dart' show manifest;
import 'media_work_session_test.dart' as media;

const _wait = Duration(seconds: 10);

final class _OwnershipWriteGate extends IOOverrides {
  _OwnershipWriteGate(this.stagingPath);
  final String stagingPath;
  bool armed = false;
  int openWriters = 0;
  final entered = Completer<void>(), release = Completer<void>();

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return p.equals(
          p.normalize(p.absolute(path)),
          p.normalize(p.absolute(stagingPath)),
        )
        ? _OwnershipFile(file, this)
        : file;
  }
}

/// Pause after the real staging bytes have been written/flushed, keeping the
/// actual OS file handle open. Every other path uses the native filesystem.
class _OwnershipFile implements File {
  _OwnershipFile(this.inner, this.gate);
  final File inner;
  final _OwnershipWriteGate gate;
  @override
  String get path => inner.path;
  @override
  Future<File> rename(String newPath) => inner.rename(newPath);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    if (!gate.armed) {
      return inner.writeAsString(
        contents,
        mode: mode,
        encoding: encoding,
        flush: flush,
      );
    }
    final handle = await inner.open(mode: mode);
    gate.openWriters++;
    try {
      await handle.writeString(contents, encoding: encoding);
      if (flush) await handle.flush();
      if (!gate.entered.isCompleted) gate.entered.complete();
      await gate.release.future;
    } finally {
      await handle.close();
      gate.openWriters--;
    }
    return inner;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Only transport, the existing SQL-close seam and worker diagnostics are
/// controlled. Registry, interpreter, media, preparation and upload are real.
class _Registry extends FingerprintRegistry {
  _Registry(media.Fixture fixture, HostCacheManager cache)
    : super(
        fixture.registry.store,
        fixture.registry.packages,
        fixture.registry.bridge,
        fixture.platform,
        cache,
      );

  void Function(bool)? activity;
  @override
  void Function(bool)? get imagePreparationActivity => activity;
}

class _ResponseGate {
  _ResponseGate() {
    body = StreamController<Uint8List>(
      onListen: () => entered.complete(),
      onCancel: () async {
        cancelling.complete();
        await release.future;
      },
    );
  }

  final entered = Completer<void>();
  final cancelling = Completer<void>();
  final release = Completer<void>();
  late final StreamController<Uint8List> body;

  ResponseBody response() => ResponseBody(
    body.stream,
    200,
    headers: {
      'content-type': ['application/json'],
    },
  );

  void allowClose() {
    if (!release.isCompleted) release.complete();
  }

  Future<void> close() async {
    allowClose();
    final draining = entered.isCompleted ? null : body.stream.drain<void>();
    await body.close();
    await draining;
  }
}

class _Fixture {
  _Fixture(this.base, this.registry, this.work, this.peer);
  final media.Fixture base;
  final _Registry registry;
  final SourceWork work;
  final ServicePeer peer;
  final inputs = <MediaWorkSession>[];
  final gates = <_ResponseGate>[];
  final caches = <ControlledFingerprintCache>[];
  late File thumbnail;
  Matcher? expectedCloseFailure;

  MediaWorkSession input() {
    final value = MediaWorkSession(
      registry,
      work,
      asset: AssetRef(work.ref, 'page-1'),
      page: 1,
      purpose: MediaWorkPurpose.imageSearch,
      maxBytes: 2 * 1024 * 1024,
      totalBytes: 8 * 1024 * 1024,
    );
    inputs.add(value);
    return value;
  }

  _ResponseGate holdResponse() {
    final gate = _ResponseGate();
    gates.add(gate);
    peer.respond = (_) async => gate.response();
    return gate;
  }

  Future<Completer<ControlledFingerprintCache>> blockSql({
    Object? error,
  }) async {
    thumbnail = await registry.media(
      AssetRef(work.ref, 'page-1', quality: 'thumbnail'),
    );
    final created = Completer<ControlledFingerprintCache>();
    registry.featureCacheFactory = (root) async {
      final inner = await AssetFingerprintCache.open(root);
      await inner.usage();
      final cache = ControlledFingerprintCache(inner, closeError: error);
      caches.add(cache);
      created.complete(cache);
      return cache;
    };
    return created;
  }

  Future<void> expectSqlLease(CacheClearResult clear) async {
    expect(clear.failures, isEmpty);
    expect(clear.skipped, greaterThanOrEqualTo(2));
    expect(
      await thumbnail.readAsBytes(),
      await base.platform.file.readAsBytes(),
    );
    expect(
      await File(
        p.join(
          registry.cache.temporary.path,
          'asset-fingerprints',
          'features.sqlite3',
        ),
      ).exists(),
      isTrue,
    );
  }

  Future<void> close() async {
    for (final gate in gates) {
      gate.allowClose();
    }
    for (final cache in caches) {
      if (!cache.release.isCompleted) cache.release.complete();
    }
    try {
      await registry.disposeCache().timeout(_wait);
    } catch (error) {
      if (expectedCloseFailure case final matcher?) {
        expect(error, matcher);
      } else {
        rethrow;
      }
    } finally {
      for (final input in inputs) {
        await input.close().timeout(_wait);
      }
      for (final gate in gates) {
        await gate.close().timeout(_wait);
      }
      // Explicit cleanup of this fixture's SQL connection after injected
      // failure. Product ownership remains poisoned; no recovery is claimed.
      for (final cache in caches) {
        await cache.inner.close().timeout(_wait);
      }
      await registry.closePlayback();
      await registry.cache.flushOwnership();
      registry.bridge.http.close(force: true);
    }
  }
}

Future<_Fixture> _fixture() async {
  final base = await media.fixture();
  await base.platform.file.writeAsBytes(
    image.encodePng(codec.quadrants()),
    flush: true,
  );
  final registry = _Registry(base, HostCacheManager(base.platform.file.parent));
  // The platform returns its host-owned cache copy, matching the existing
  // fingerprint fixture. Keep the synthetic source.png immutable and outside
  // cache eligibility; source-123 is a real browsing entry protected by leases.
  final cachedInput = await File(
    p.join(registry.cache.temporary.path, 'source-123'),
  ).writeAsBytes(await base.platform.file.readAsBytes(), flush: true);
  base.platform.returnedFile = (_) => cachedInput;
  final peer = ServicePeer();
  registry.bridge.http.httpClientAdapter = peer;
  registry.packages.bundled['engine'] = SourcePackage(
    PluginManifest.fromJson({
      ...manifest(service: true),
      'id': 'engine',
      'permissions': ['upload', 'auth', 'secrets'],
    }),
    serviceScript,
  );
  await registry.store.save(
    const SourceInstance(
      id: 'engine.one',
      pluginId: 'engine',
      name: 'Synthetic engine',
      role: SourcePluginRole.imageSearch,
    ),
  );
  final fixture = _Fixture(
    base,
    registry,
    await registry.getWork(const WorkRef('one', 'work')),
    peer,
  );
  addTearDown(fixture.close);
  return fixture;
}

Future<void> _fingerprint(_Fixture fixture) => fixture.registry
    .fingerprintCachedThumbnail(
      AssetRef(fixture.work.ref, 'page-1', quality: 'thumbnail'),
      cancellation: PluginCancellation(),
      isCurrent: () => true,
    )
    .then<void>((_) {});

Future<SourceImageSearchPage> _search(
  _Fixture fixture,
  MediaWorkSession input,
) => fixture.registry.searchPreparedImage(
  'engine.one',
  input,
  encoding: (mimeType: 'image/png', width: 24, height: 16),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    root = media.root = await Directory.systemTemp.createTemp('search-close-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
  });
  tearDownAll(() async {
    final absolute = p.normalize(p.absolute(root.path));
    expect(
      p.isWithin(p.normalize(p.absolute(Directory.systemTemp.path)), absolute),
      isTrue,
    );
    expect(p.basename(absolute), startsWith('search-close-'));
    await root.delete(recursive: true);
  });

  test(
    'lazy total close publishes one future before reentry and rejects new work',
    () async {
      final fixture = await _fixture();
      final registry = fixture.registry;
      Future<void>? reentered;
      final diagnostics = CallbackCloseDiagnostics(() {
        reentered = registry.disposeCache();
      });
      registry.diagnosticsOverride = diagnostics;
      final input = fixture.input();
      final closing = registry.disposeCache();
      expect(reentered, same(closing));
      expect(registry.disposeCache(), same(closing));
      await closing.timeout(_wait);
      expect(diagnostics.closeCalls, 1);
      await expectLater(
        registry.prepareImageSearchImage(input, codec.limits()),
        throwsA(media.code('cancelled')),
      );
      await expectLater(
        _search(fixture, input),
        throwsA(media.code('cancelled')),
      );
      expect(() => _fingerprint(fixture), throwsA(media.code('cancelled')));
      expect(fixture.peer.requests, isEmpty);
    },
  );

  test(
    'SQL, upload and CPU consumers close independently before total settlement',
    () async {
      final fixture = await _fixture();
      final registry = fixture.registry;
      final original = await fixture.base.platform.file.readAsBytes();
      final cacheCreated = await fixture.blockSql();
      final fingerprint = expectLater(
        _fingerprint(fixture),
        throwsA(media.code('cancelled')),
      );
      final cache = await cacheCreated.future.timeout(_wait);
      await cache.entered.future.timeout(_wait);
      final gate = fixture.holdResponse();
      final upload = fixture.input();
      late File uploadCopy;
      var published = false;
      final rejectedUpload = expectLater(
        upload.use((file, _, _) async {
          uploadCopy = file;
          final page = await _search(fixture, upload);
          published = true;
          return page;
        }),
        throwsA(media.code('cancelled')),
      );
      await gate.entered.future.timeout(_wait);

      final activity = <bool>[];
      final startedClose = Completer<void>();
      late Future<void> closing;
      registry.activity = (running) {
        activity.add(running);
        if (running) {
          closing = registry.disposeCache();
          startedClose.complete();
        }
      };
      final preparing = fixture.input();
      final preparationCancelled = Completer<void>();
      final releasePreparation = Completer<void>();
      addTearDown(() {
        if (!releasePreparation.isCompleted) releasePreparation.complete();
      });
      late File preparationCopy;
      final rejectedPreparation = expectLater(
        preparing.use((file, _, _) async {
          preparationCopy = file;
          try {
            await registry.prepareImageSearchImage(preparing, codec.limits());
            fail('Closing worker must not publish prepared pixels');
          } on PluginExecutionException catch (error) {
            if (error.code != 'cancelled') rethrow;
            preparationCancelled.complete();
            await releasePreparation.future;
            rethrow;
          }
        }),
        throwsA(media.code('cancelled')),
      );
      await startedClose.future.timeout(_wait);
      var settled = false;
      final observed = closing.then((_) => settled = true);
      expect(registry.disposeCache(), same(closing));
      try {
        await gate.cancelling.future.timeout(_wait);
        await preparationCancelled.future.timeout(_wait);
        expect(activity, [true, false]);
        expect(await preparationCopy.exists(), isTrue);
        expect(settled, isFalse);
        expect(await uploadCopy.exists(), isTrue);
        final clear = await registry.cache.clear({CacheCategory.browsing});
        await fixture.expectSqlLease(clear);
        expect(() => _fingerprint(fixture), throwsA(media.code('cancelled')));
        cache.release.complete();
        await fingerprint.timeout(_wait);
        expect(cache.closeCalls, 1);
        expect(settled, isFalse);
        expect(await uploadCopy.exists(), isTrue);
        // A valid result delivered after cancellation is discarded by the real
        // response consumer and cannot become a service page.
        gate.body.add(
          Uint8List.fromList(
            utf8.encode(
              '{"candidates":[{"id":"late","sourceUrl":"https://public.example/late"}]}',
            ),
          ),
        );
        gate.allowClose();
        await rejectedUpload.timeout(_wait);
        expect(settled, isFalse);
        expect(await preparationCopy.exists(), isTrue);
      } finally {
        if (!cache.release.isCompleted) cache.release.complete();
        gate.allowClose();
        if (!releasePreparation.isCompleted) releasePreparation.complete();
        await rejectedUpload.timeout(_wait);
        await rejectedPreparation.timeout(_wait);
        await fingerprint.timeout(_wait);
        await observed.timeout(_wait);
      }
      expect(published, isFalse);
      expect(settled, isTrue);
      expect(await uploadCopy.exists(), isFalse);
      expect(await preparationCopy.exists(), isFalse);
      expect(await fixture.base.platform.file.readAsBytes(), original);
      final leftovers = await registry.cache.temporary
          .list()
          .where(
            (entry) =>
                p.basename(entry.path).startsWith('wowgallery-work-') ||
                p.basename(entry.path).startsWith('media-work-'),
          )
          .toList();
      expect(leftovers, isEmpty);
      expect(
        (await registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        2,
      );
    },
  );

  for (final diagnosticsFailure in [false, true]) {
    test(
      'real SQL failure with diagnostics=$diagnosticsFailure waits for the upload consumer',
      () async {
        final fixture = await _fixture();
        final registry = fixture.registry;
        final sqlError = StateError('synthetic SQL close failure');
        final diagnosticsError = StateError(
          'synthetic diagnostics close failure',
        );
        final Matcher failure = diagnosticsFailure
            ? isA<SourceCloseFailures>()
                  .having((e) => e.failures.keys.toSet(), 'owners', {
                    'diagnostics',
                    'fingerprints',
                  })
                  .having(
                    (e) => e.failures['diagnostics']!.error,
                    'diagnostics error',
                    same(diagnosticsError),
                  )
                  .having(
                    (e) => e.failures['fingerprints']!.error,
                    'SQL error',
                    same(sqlError),
                  )
            : same(sqlError);
        fixture.expectedCloseFailure = failure;
        final cacheCreated = await fixture.blockSql(error: sqlError);
        final fingerprint = expectLater(
          _fingerprint(fixture),
          throwsA(same(sqlError)),
        );
        final cache = await cacheCreated.future.timeout(_wait);
        await cache.entered.future.timeout(_wait);
        final gate = fixture.holdResponse();
        final input = fixture.input();
        late File copy;
        final upload = expectLater(
          input.use((file, _, _) {
            copy = file;
            return _search(fixture, input);
          }),
          throwsA(media.code('cancelled')),
        );
        await gate.entered.future.timeout(_wait);
        if (diagnosticsFailure) {
          registry.diagnosticsOverride = CallbackCloseDiagnostics(
            () => throw diagnosticsError,
          );
        }
        final closing = registry.disposeCache();
        Object? observedError;
        final observed = closing.then<void>(
          (_) => fail('Both errors must remain observable'),
          onError: (Object error, StackTrace stack) {
            observedError = error;
          },
        );
        expect(registry.disposeCache(), same(closing));
        try {
          await gate.cancelling.future.timeout(_wait);
          cache.release.complete();
          await fingerprint.timeout(_wait);
          expect(observedError, isNull);
          expect(await copy.exists(), isTrue);
          final clear = await registry.cache.clear({CacheCategory.browsing});
          await fixture.expectSqlLease(clear);
        } finally {
          if (!cache.release.isCompleted) cache.release.complete();
          gate.allowClose();
          await upload.timeout(_wait);
          await observed.timeout(_wait);
        }
        expect(observedError, failure);
        expect(registry.disposeCache(), same(closing));
        await expectLater(
          registry.disposeCache(),
          throwsA(same(observedError)),
        );
        expect(await copy.exists(), isFalse);
      },
    );
  }

  test(
    'a feature cache opening after close is rejected and actually closed before settlement',
    () async {
      final fixture = await _fixture();
      final registry = fixture.registry;
      await registry.media(
        AssetRef(fixture.work.ref, 'page-1', quality: 'thumbnail'),
      );
      final opened = Completer<ControlledFingerprintCache>();
      final allowReturn = Completer<void>();
      registry.featureCacheFactory = (root) async {
        final inner = await AssetFingerprintCache.open(root);
        await inner.usage();
        final cache = ControlledFingerprintCache(inner)..release.complete();
        fixture.caches.add(cache);
        opened.complete(cache);
        await allowReturn.future;
        return cache;
      };
      final fingerprint = expectLater(
        _fingerprint(fixture),
        throwsA(media.code('cancelled')),
      );
      final cache = await opened.future.timeout(_wait);
      final closing = registry.disposeCache();
      var settled = false;
      final observed = closing.then((_) => settled = true);
      try {
        expect(registry.disposeCache(), same(closing));
        await Future<void>.delayed(Duration.zero);
        expect(settled, isFalse);
        expect(cache.closeCalls, 0);
        final clear = await registry.cache.clear({CacheCategory.browsing});
        expect(clear.deletedFiles, 0);
        expect(clear.skipped, greaterThanOrEqualTo(2));
      } finally {
        allowReturn.complete();
        await fingerprint.timeout(_wait);
        await observed.timeout(_wait);
      }
      expect(cache.closeCalls, 1);
      expect(settled, isTrue);
      final reopened = await AssetFingerprintCache.open(
        registry.cache.temporary,
      );
      try {
        expect((await reopened.usage()).entries, 0);
      } finally {
        await reopened.close();
      }
      expect(
        (await registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        2,
      );
    },
  );

  test(
    'Registry waits for ownership writes scheduled by reviewed-input close',
    () async {
      final fixture = await _fixture();
      final registry = fixture.registry;
      final original = await fixture.base.platform.file.readAsBytes();
      final gate = _OwnershipWriteGate(
        p.join(
          registry.cache.temporary.path,
          '.wowgallery-cache-owners.json.tmp',
        ),
      );
      await IOOverrides.runWithIOOverrides(() async {
        final session = ImageSearchSession(
          registry,
          fixture.work,
          page: 1,
          quality: 'original',
        );
        Future<void>? closing;
        try {
          await session.prepare(['engine.one']);
          await registry.cache.flushOwnership();
          gate.armed = true;
          var settled = false;
          closing = registry.disposeCache().then((_) => settled = true);
          await gate.entered.future.timeout(_wait);
          await Future<void>.delayed(Duration.zero);
          expect(gate.openWriters, 1);
          expect(
            settled,
            isFalse,
            reason:
                'The real attribution staging handle must close before Registry disposal completes',
          );
        } finally {
          if (!gate.release.isCompleted) gate.release.complete();
          await registry.cache.flushOwnership();
          await session.close();
          await closing;
        }
      }, gate);
      expect(gate.openWriters, 0);
      expect(await File(gate.stagingPath).exists(), isFalse);
      expect(await fixture.base.platform.file.readAsBytes(), original);
      expect(fixture.peer.requests, isEmpty);
    },
  );
}
