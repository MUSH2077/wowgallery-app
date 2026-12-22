import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wowgallery/plugins/asset_fingerprints.dart';
import 'package:wowgallery/plugins/plugin_runtime.dart';

void main() {
  late Directory folder;
  late AssetFingerprintWorker worker;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('fingerprint-lifecycle-');
    worker = AssetFingerprintWorker();
  });
  tearDown(() async {
    worker.dispose();
    await folder.delete(recursive: true);
  });
  Future<File> picture([String name = 'input.png', int red = 0]) =>
      File('${folder.path}/$name').writeAsBytes(
        img.encodePng(
          img.fill(
            img.Image(width: 64, height: 48),
            color: img.ColorRgb8(red, 128, 64),
          ),
        ),
      );
  Future<FingerprintResult> compute(
    File file, {
    PluginCancellation? cancellation,
    bool Function()? isCurrent,
    FingerprintLookup? lookup,
  }) => worker.compute(
    file,
    cancellation: cancellation ?? PluginCancellation(),
    isCurrent: isCurrent ?? () => true,
    lookup: lookup,
  );

  test('cached features use actual input digest before decode', () async {
    final file = await picture();
    final feature = (await compute(file)).feature!;
    var lookups = 0;
    final cached = await compute(
      file,
      lookup: (digest) async {
        lookups++;
        expect(digest, feature.byteDigest);
        return feature;
      },
    );
    expect(cached.status, FingerprintStatus.ready);
    expect(cached.fromCache, true);
    expect(identical(cached.feature, feature), true);
    expect(lookups, 1);
  });

  test(
    'wrong cached digest and local lookup failures remain explicit',
    () async {
      final a = await picture('a.png', 10), b = await picture('b.png', 20);
      final feature = (await compute(a)).feature!;
      final wrong = await compute(b, lookup: (_) async => feature);
      expect(wrong.status, FingerprintStatus.workerFailure);
      expect(wrong.error, isA<StateError>());
      const failure = FileSystemException('Synthetic local cache failure');
      final failed = await compute(a, lookup: (_) async => throw failure);
      expect(failed.status, FingerprintStatus.workerFailure);
      expect(identical(failed.error, failure), true);
      expect(worker.isBusy, false);
    },
  );

  test(
    'active cancellation terminates its worker without retaining a backlog',
    () async {
      final file = await picture();
      final cancellation = PluginCancellation();
      final entered = Completer<void>(),
          release = Completer<AssetFingerprint?>();
      final active = compute(
        file,
        cancellation: cancellation,
        lookup: (_) {
          entered.complete();
          return release.future;
        },
      );
      await entered.future;
      expect(worker.isBusy, true);
      expect((await compute(file)).status, FingerprintStatus.busy);
      cancellation.cancel();
      expect((await active).status, FingerprintStatus.cancelled);
      expect(worker.isBusy, false);
      release.complete(null);
      expect((await compute(file)).status, FingerprintStatus.ready);
    },
  );

  test('disposal stops an active job and rejects new submissions', () async {
    final file = await picture();
    final entered = Completer<void>(), release = Completer<AssetFingerprint?>();
    final active = compute(
      file,
      lookup: (_) {
        entered.complete();
        return release.future;
      },
    );
    await entered.future;
    worker.dispose();
    expect((await active).status, FingerprintStatus.cancelled);
    release.complete(null);
    expect((await compute(file)).status, FingerprintStatus.cancelled);
  });

  test(
    'an old execution context cannot publish after a deferred cache read',
    () async {
      final file = await picture();
      var current = true;
      final entered = Completer<void>(),
          release = Completer<AssetFingerprint?>();
      final active = compute(
        file,
        isCurrent: () => current,
        lookup: (_) {
          entered.complete();
          return release.future;
        },
      );
      await entered.future;
      current = false;
      release.complete(null);
      final obsolete = await active;
      expect(obsolete.status, FingerprintStatus.obsolete);
      expect(obsolete.feature, null);
    },
  );

  test(
    'a deadline bounds deferred lookup and releases the worker slot',
    () async {
      worker.dispose();
      worker = AssetFingerprintWorker(
        timeout: const Duration(milliseconds: 500),
      );
      final file = await picture();
      final release = Completer<AssetFingerprint?>();
      final result = await compute(file, lookup: (_) => release.future);
      expect(result.status, FingerprintStatus.timedOut);
      expect(worker.isBusy, false);
      release.complete(null);
    },
  );

  test(
    'obsolete submissions and excessive budgets do not start workers',
    () async {
      expect(
        (await compute(
          File('${folder.path}/absent'),
          isCurrent: () => false,
        )).status,
        FingerprintStatus.obsolete,
      );
      expect(worker.isBusy, false);
      expect(
        () => AssetFingerprintWorker(timeout: const Duration(seconds: 3)),
        throwsArgumentError,
      );
    },
  );
}
