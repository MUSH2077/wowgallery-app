import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wowgallery/plugins/asset_fingerprint_cache.dart';
import 'package:wowgallery/plugins/asset_fingerprints.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/core/host_diagnostics.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'fingerprint_host_fixture.dart';

Matcher _code(String value) => isA<PluginExecutionException>().having(
  (error) => error.code,
  'code',
  value,
);

/// Shared acceptance behavior, executed with real SQLite both on host and QA.
Future<void> verifyBlockedFingerprintClose(FingerprintHostFixture f) async {
  await f.warm();
  final created = Completer<ControlledFingerprintCache>();
  f.registry.featureCacheFactory = (root) async {
    final cache = ControlledFingerprintCache(
      await AssetFingerprintCache.open(root),
    );
    created.complete(cache);
    return cache;
  };
  final pending = f.compute();
  final rejected = expectLater(pending, throwsA(_code('cancelled')));
  final cache = await created.future;
  await cache.entered.future;
  f.platform.mediaEntered = Completer<void>();
  final mediaEntered = f.platform.mediaEntered!.future;
  f.platform.mediaRelease = Completer<void>();
  f.platform.mediaCancelled = Completer<void>();
  f.registry.cacheOnly = false;
  final media = f.registry.media(f.ref('page-2'));
  final mediaRejected = expectLater(media, throwsA(isA<DioException>()));
  await mediaEntered;
  final closing = f.registry.disposeCache();
  expect(identical(closing, f.registry.disposeCache()), true);
  try {
    await f.platform.mediaCancelled!.future.timeout(const Duration(seconds: 5));
    final clear = await f.registry.cache.clear({CacheCategory.browsing});
    expect(clear.deletedFiles, 0);
    expect(clear.skipped, greaterThanOrEqualTo(2));
    expect(() => f.compute(), throwsA(_code('cancelled')));
  } finally {
    cache.release.complete();
    await mediaRejected;
    await closing;
  }
  await rejected;
  expect(cache.closeCalls, 1);
  expect(
    (await f.registry.cache.clear({CacheCategory.browsing})).deletedFiles,
    2,
  );
}

Future<void> verifyFailedFingerprintClose(FingerprintHostFixture f) async {
  await f.warm();
  final error = StateError('synthetic SQL close failure');
  final created = Completer<ControlledFingerprintCache>();
  f.registry.featureCacheFactory = (root) async {
    final cache = ControlledFingerprintCache(
      await AssetFingerprintCache.open(root),
      closeError: error,
    );
    created.complete(cache);
    return cache;
  };
  final pending = f.compute();
  final rejected = expectLater(pending, throwsA(same(error)));
  final cache = await created.future;
  await cache.entered.future;
  final closing = f.registry.disposeCache();
  f.expectedCloseError = error;
  final closeRejected = expectLater(closing, throwsA(same(error)));
  cache.release.complete();
  try {
    await rejected;
    await closeRejected;
    final clear = await f.registry.cache.clear({CacheCategory.browsing});
    expect(clear.deletedFiles, 0);
    expect(clear.skipped, greaterThanOrEqualTo(2));
    expect(identical(closing, f.registry.disposeCache()), true);
  } finally {
    // Explicit test-only cleanup after the injected error; not a production
    // retry or recovery path. The poisoned owner keeps all of its protections.
    await cache.inner.close();
  }
}

class CallbackCloseDiagnostics implements HostDiagnostics {
  CallbackCloseDiagnostics(this.onClose);
  final void Function() onClose;
  final _inner = HostDiagnostics();
  int closeCalls = 0;
  @override
  void dispose() {
    closeCalls++;
    try {
      onClose();
    } finally {
      _inner.dispose();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Real local SQLite operations with a controllable close boundary. Test-only:
/// production has no timeout/force-close shortcut or configurable cache factory.
class ControlledFingerprintCache implements AssetFingerprintCache {
  ControlledFingerprintCache(this.inner, {this.closeError});
  final AssetFingerprintCache inner;
  final Object? closeError;
  final entered = Completer<void>(), release = Completer<void>();
  Future<void>? _closing;
  int closeCalls = 0;
  @override
  int get maxBytes => inner.maxBytes;
  @override
  int get maxEntries => inner.maxEntries;
  @override
  FingerprintCacheTicket ticket({
    required PluginCancellation cancellation,
    required bool Function() isCurrent,
  }) => inner.ticket(cancellation: cancellation, isCurrent: isCurrent);
  @override
  Future<AssetFingerprint?> lookup(
    String digest, {
    required FingerprintCacheTicket ticket,
  }) => inner.lookup(digest, ticket: ticket);
  @override
  Future<FingerprintCacheWriteStatus> store(
    AssetFingerprint feature, {
    required FingerprintCacheTicket ticket,
  }) => inner.store(feature, ticket: ticket);
  @override
  Future<({int entries, int featureBytes})> usage() => inner.usage();
  @override
  Future<void> rebuild() => inner.rebuild();
  @override
  void invalidatePendingWrites() => inner.invalidatePendingWrites();
  @override
  Future<void> close() => _closing ??= (() async {
    closeCalls++;
    entered.complete();
    await release.future;
    if (closeError case final error?) throw error;
    await inner.close();
  })();
}
