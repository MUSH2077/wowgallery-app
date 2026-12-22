import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';
import 'package:wowgallery/core/host_cache.dart';
import 'package:wowgallery/plugins/asset_fingerprints.dart';
import 'package:wowgallery/plugins/asset_fingerprint_cache.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';
import 'package:wowgallery/plugins/plugin_packages.dart';

import '../support/fingerprint_host_fixture.dart';
import '../support/fingerprint_close_fixture.dart';

Matcher errorCode(String code) =>
    isA<PluginExecutionException>().having((value) => value.code, 'code', code);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('fingerprint-host-test-');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  Future<FingerprintHostFixture> fixture({
    String? quality,
    bool omit = false,
  }) async {
    final value = await fingerprintHostFixture(
      root,
      actualQuality: quality,
      omitQuality: omit,
    );
    addTearDown(value.close);
    return value;
  }

  test('cache miss never activates a plugin or fetches content', () async {
    final f = await fixture();
    f.registry.cacheOnly = true;
    expect(await f.compute(), isNull);
    expect(f.platform.reads, 0);
    expect(
      await Directory('${f.root.path}/asset-fingerprints').exists(),
      false,
    );
  });

  test(
    'exact cached thumbnail computes then reuses persisted features without another read',
    () async {
      final f = await fixture();
      await f.warm();
      final first = (await f.compute())!;
      if (first.status != FingerprintStatus.ready) {
        stderr.writeln(
          'Synthetic first thumbnail: ${first.status.name}; worker ${first.elapsed.inMilliseconds} ms',
        );
      }
      expect(first.status, FingerprintStatus.ready);
      expect(first.fromCache, false);
      final second = (await f.compute())!;
      expect(second.status, FingerprintStatus.ready);
      expect(second.fromCache, true);
      expect(second.feature!.toJson(), first.feature!.toJson());
      expect(f.platform.reads, 1);
      final usage = await f.registry.cache.inspect();
      expect(usage[CacheCategory.browsing]!.files, 2);
      expect(
        (await f.registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        2,
      );
    },
  );

  test(
    'other pages and fallback or unverified quality never become input',
    () async {
      for (final f in [
        await fixture(quality: 'original'),
        await fixture(omit: true),
        await fixture(),
      ]) {
        await f.warm(
          page:
              f.registry.store.find('one').config['quality'] == null &&
                  f.registry.store.find('one').config['omit'] == false
              ? 'page-2'
              : 'page-1',
        );
        expect(await f.compute(), isNull);
        expect(f.platform.reads, 1);
      }
      final f = await fixture();
      await f.warm(quality: 'original');
      expect(await f.compute(), isNull);
      expect(
        () =>
            f.compute(asset: const AssetRef(WorkRef('one', 'work'), 'page-1')),
        throwsArgumentError,
      );
    },
  );

  test(
    'permission denial remains explicit even when a digest feature is cached',
    () async {
      final f = await fixture();
      await f.warm();
      expect((await f.compute())!.status, FingerprintStatus.ready);
      f.platform.allowed = false;
      await expectLater(f.compute(), throwsA(errorCode('permission')));
      expect(f.platform.reads, 1);
    },
  );

  test(
    'busy admission and cancellation retain the selected input until settled',
    () async {
      final f = await fixture();
      await f.warm();
      f.platform.entered = Completer<void>();
      final entered = f.platform.entered!.future;
      f.platform.release = Completer<void>();
      final cancellation = PluginCancellation();
      final pending = f.compute(cancellation: cancellation);
      final rejected = expectLater(pending, throwsA(errorCode('cancelled')));
      await entered;
      expect(() => f.compute(), throwsA(errorCode('busy')));
      expect(
        (await f.registry.cache.clear({CacheCategory.browsing})).skipped,
        1,
      );
      cancellation.cancel();
      await rejected.timeout(const Duration(seconds: 5));
      expect(f.platform.release!.isCompleted, false);
      expect(
        (await f.registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        1,
      );
    },
  );

  test(
    'source disable and restore cannot resurrect a pending input or old cached receipt',
    () async {
      final f = await fixture();
      await f.warm();
      f.platform.entered = Completer<void>();
      final entered = f.platform.entered!.future;
      f.platform.release = Completer<void>();
      final pending = f.compute();
      final rejected = expectLater(pending, throwsA(errorCode('auth_changed')));
      await entered;
      final source = f.registry.store.find('one');
      await f.registry.store.save(source.copyWith(enabled: false));
      await f.registry.store.save(source);
      f.platform.release!.complete();
      await rejected;
      await expectLater(f.compute(), throwsA(errorCode('auth_changed')));
      expect(
        await Directory('${f.root.path}/asset-fingerprints').exists(),
        false,
      );
    },
  );

  test(
    'route generation change before publication rejects feature caching',
    () async {
      final f = await fixture();
      await f.warm();
      var current = true;
      f.platform.onCheck = (count) async {
        if (count == 2) current = false;
      };
      await expectLater(
        f.compute(current: () => current),
        throwsA(errorCode('auth_changed')),
      );
      expect(f.platform.reads, 1);
    },
  );

  test(
    'registry disposal waits for active input release and rejects new work',
    () async {
      final f = await fixture();
      await f.warm();
      f.platform.entered = Completer<void>();
      final entered = f.platform.entered!.future;
      f.platform.release = Completer<void>();
      final pending = f.compute();
      final rejected = expectLater(pending, throwsA(errorCode('cancelled')));
      await entered;
      final closing = f.registry.disposeCache();
      await rejected.timeout(const Duration(seconds: 5));
      await closing.timeout(const Duration(seconds: 5));
      expect(f.platform.release!.isCompleted, false);
      expect(() => f.compute(), throwsA(errorCode('cancelled')));
      expect(
        (await f.registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        1,
      );
    },
  );
  test(
    'permission deadline releases input even when the native check never replies',
    () async {
      final f = await fixture();
      await f.warm();
      f.platform.release = Completer<void>();
      await expectLater(f.compute(), throwsA(isA<TimeoutException>()));
      expect(f.platform.release!.isCompleted, false);
      expect(
        (await f.registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        1,
      );
    },
  );

  test(
    'first media read observes disable/restore while plugin loading is pending',
    () async {
      final f = await fixture();
      f.registry.packageEntered = Completer<void>();
      final entered = f.registry.packageEntered!.future;
      f.registry.packageRelease = Completer<void>();
      final warm = f.warm();
      await entered;
      final original = f.registry.store.find('one');
      await f.registry.store.save(original.copyWith(enabled: false));
      await f.registry.store.save(original);
      f.registry.packageRelease!.complete();
      await warm;
      await expectLater(f.compute(), throwsA(errorCode('auth_changed')));
      expect(f.platform.reads, 1);
    },
  );

  test(
    'account and plugin generation changes reject old cached receipts',
    () async {
      for (final kind in ['account', 'plugin', 'login']) {
        final f = await fixture();
        await f.warm();
        if (kind == 'plugin') {
          await f.registry.packages.setEnabled('fixture', false);
          await f.registry.packages.setEnabled('fixture', true);
        } else {
          await f.registry.invalidateAccount(
            'one',
            revokeFavoriteCovers: false,
            authenticationFailure: kind == 'login',
          );
        }
        if (kind == 'account') {
          expect(await f.compute(), isNull);
        } else {
          await expectLater(f.compute(), throwsA(errorCode('auth_changed')));
        }
        expect(f.platform.reads, 1);
      }
    },
  );

  test(
    'guarded credential renewal and unrelated navigation preserve cached input',
    () async {
      final f = await fixture();
      await f.warm();
      f.registry.cacheOnly = false;
      await f.registry.call('one', 'refreshAuth', {});
      await f.registry.store.save(
        f.registry.store.find('one').copyWith(navigation: {'entry': 'other'}),
      );
      await f.registry.packages.setEnabled('unrelated', false);
      f.registry.cacheOnly = true;
      expect((await f.compute())!.status, FingerprintStatus.ready);
      expect(f.platform.reads, 1);
    },
  );
  test(
    'fresh media after account or plugin changes survives later navigation',
    () async {
      for (final kind in ['account', 'plugin']) {
        final f = await fixture();
        if (kind == 'plugin') await f.installAuthorizedFixture();
        await f.warm();
        if (kind == 'account') {
          await f.registry.invalidateAccount(
            'one',
            revokeFavoriteCovers: false,
          );
        } else {
          await f.registry.packages.setEnabled('fixture', false);
          await f.registry.packages.setEnabled('fixture', true);
        }
        await f.warm(fresh: true);
        await f.registry.store.save(
          f.registry.store.find('one').copyWith(navigation: {'entry': 'other'}),
        );
        expect((await f.compute())!.status, FingerprintStatus.ready);
        expect(f.platform.reads, 2);
      }
    },
  );
  test(
    'same activation epoch still retains the declaration actually used for new media',
    () async {
      final f = await fixture();
      await f.warm();
      f.registry.cacheOnly = false;
      final previous = await f.registry.package('fixture');
      f.registry.packageOverride = SourcePackage(
        PluginManifest.fromJson({
          ...previous.manifest.toJson(),
          'name': 'Changed authorized declaration',
        }),
        previous.source,
      );
      await f.warm(page: 'page-2');
      expect(
        (await f.compute(asset: f.ref('page-2')))!.status,
        FingerprintStatus.ready,
      );
      expect(
        f.platform.lastCachedManifest!.name,
        'Changed authorized declaration',
      );
      expect(f.platform.reads, 2);
    },
  );

  test(
    'media cache retains the manifest used inside the actual load operation',
    () async {
      final f = await fixture();
      await f.warm();
      f.registry.cacheOnly = false;
      final previous = await f.registry.package('fixture');
      final changed = SourcePackage(
        PluginManifest.fromJson({
          ...previous.manifest.toJson(),
          'name': 'Actual load authorization',
        }),
        previous.source,
      );
      final epoch = f.registry.packages.activationEpoch('fixture');
      var reads = 0;
      f.registry.packageProvider = (_) async =>
          ++reads == 1 ? previous : changed;
      await f.warm(page: 'page-2');
      final beforeCompute = reads;
      expect(
        (await f.compute(asset: f.ref('page-2')))!.status,
        FingerprintStatus.ready,
      );
      expect(f.platform.lastCachedManifest!.name, 'Actual load authorization');
      expect(reads, beforeCompute);
      expect(f.registry.packages.activationEpoch('fixture'), epoch);
    },
  );

  test(
    'active SQLite and source files survive a normal browsing-cache clear',
    () async {
      final f = await fixture();
      await f.warm();
      var activeClearAttempted = false;
      f.platform.onCheck = (count) async {
        if (count == 3) {
          final clear = await f.registry.cache.clear({CacheCategory.browsing});
          expect(clear.deletedFiles, 0);
          expect(clear.skipped, greaterThanOrEqualTo(2));
          activeClearAttempted = true;
        }
      };
      expect((await f.compute())!.status, FingerprintStatus.ready);
      expect(activeClearAttempted, true);
      expect(
        (await f.registry.cache.clear({CacheCategory.browsing})).deletedFiles,
        2,
      );
    },
  );

  test(
    'future feature database remains byte-identical and returns explicit failure',
    () async {
      final f = await fixture();
      await f.warm();
      final folder = await Directory(
        '${f.root.path}/asset-fingerprints',
      ).create();
      final file = File('${folder.path}/features.sqlite3');
      await createFutureFingerprintDatabase(file);
      final original = sha256.convert(await file.readAsBytes()).toString();
      final answer = (await f.compute())!;
      expect(answer.status, FingerprintStatus.workerFailure);
      expect(answer.error, isA<FingerprintCacheSchemaMismatch>());
      expect(sha256.convert(await file.readAsBytes()).toString(), original);
      expect(f.platform.reads, 1);
    },
  );

  test(
    'registry close fixes its future before synchronous reentry or failure',
    () async {
      final f = await fixture();
      final error = StateError('synthetic owner close failure');
      Future<void>? reentered;
      final diagnostics = CallbackCloseDiagnostics(() {
        reentered = f.registry.disposeCache();
        throw error;
      });
      f.registry.diagnosticsOverride = diagnostics;
      f.expectedCloseError = error;
      final closing = f.registry.disposeCache();
      expect(identical(closing, reentered), true);
      await expectLater(closing, throwsA(same(error)));
      expect(diagnostics.closeCalls, 1);
      expect(() => f.compute(), throwsA(errorCode('cancelled')));
      expect(identical(closing, f.registry.disposeCache()), true);
    },
  );

  test(
    'SQL close cannot postpone other owners cancellation or publish a late ready result',
    () async {
      final f = await fixture();
      await verifyBlockedFingerprintClose(f);
    },
  );

  test(
    'SQL close failure reaches registry shutdown and retains the whole file group',
    () async {
      final f = await fixture();
      await verifyFailedFingerprintClose(f);
    },
  );
}
