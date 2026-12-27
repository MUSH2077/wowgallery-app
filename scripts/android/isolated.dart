import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../dev_execution/resource_queue.dart';
import 'run_qa_driver.dart';

const _package = 'io.wowgallery.wowgallery.qa';

Future<String> _revision() async {
  Future<String> git(List<String> args) async {
    final result = await Process.run('git', args);
    if (result.exitCode != 0)
      throw StateError('Cannot establish checkout identity');
    return (result.stdout as String).trim();
  }

  if (await git(['status', '--porcelain', '--untracked-files=all']) != '') {
    throw StateError('Device QA requires a clean checkout');
  }
  return git(['rev-parse', 'HEAD']);
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> main(List<String> args) async {
  final build = args.length == 2 && args.first == 'qa-build';
  if (!build && (args.length != 3 || args.first != 'qa-run'))
    throw ArgumentError('Invalid device command');
  final suite = args[1];
  final (target, driver, report, isReleaseSmoke) = switch (suite) {
    'smoke' => (
      'integration_test/qa_isolation_smoke_test.dart',
      'test_driver/smoke_driver.dart',
      'qa-isolation',
      false,
    ),
    'download-commit' => (
      'integration_test/download_commit_device_test.dart',
      'test_driver/download_commit_driver.dart',
      'download-commit',
      false,
    ),
    'release-smoke' => (
      'integration_test/qa_release_smoke_main.dart',
      '',
      'release-smoke',
      true,
    ),
    _ => throw ArgumentError('Unknown isolated suite'),
  };
  final sdk = File(Platform.resolvedExecutable)
      .parent
      .parent
      .parent
      .parent
      .parent
      .path;
  final version = jsonDecode(
    await File('$sdk/bin/cache/flutter.version.json').readAsString(),
  );
  if (version['frameworkVersion'] !=
      (await File('.flutter-version').readAsString()).trim()) {
    throw StateError('Pinned Flutter required');
  }
  final revision = await _revision();
  final output = await Directory('.qa/device/$revision/$suite')
      .create(recursive: true);
  final receipt = File('${output.path}/build.json');
  final apk = File('${output.path}/candidate.apk');
  final identity = <String, Object?>{
    'revision': revision,
    'target': target,
    if (!isReleaseSmoke) 'driver': driver,
    'package': _package,
    'mode': isReleaseSmoke ? 'release' : 'profile',
    'abi': 'arm64-v8a',
    if (isReleaseSmoke) 'r8Minified': true,
    'sdk': version['frameworkRevision'],
  };
  if (build) {
    final queue = await ResourceQueue.forRepository(Directory.current);
    final lane = Platform.environment['WOWGALLERY_LANE'] ?? 'a';
    if (!{'a', 'b'}.contains(lane)) throw ArgumentError('Expected lane a or b');
    await queue.withResources(
      {
        'host:$lane',
        'gradle-cache:shared',
        await ResourceQueue.checkoutResource(Directory.current),
      },
      label: 'public-$suite-build',
      action: (lease) async {
        await lease.requireActive();
        if (await _revision() != revision)
          throw StateError('Build input changed');
        if (await receipt.exists()) await receipt.delete();
        final child = await Process.start(
          '$sdk/bin/flutter${Platform.isWindows ? ".bat" : ""}',
          [
            'build',
            'apk',
            isReleaseSmoke ? '--release' : '--profile',
            '--split-per-abi',
            '--target-platform=android-arm64',
            '--target=$target',
            '--android-project-arg=wowgalleryQa=true',
          ],
          workingDirectory: 'client',
          runInShell: Platform.isWindows,
          mode: ProcessStartMode.inheritStdio,
        );
        if (await child.exitCode != 0)
          throw StateError('Device QA build failed');
        await lease.requireActive();
        final builtApk = isReleaseSmoke
            ? 'client/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk'
            : 'client/build/app/outputs/flutter-apk/app-arm64-v8a-profile.apk';
        await File(builtApk).copy(apk.path);
        String? mappingHash;
        if (isReleaseSmoke) {
          final mapping = File(
            'client/build/app/outputs/mapping/release/mapping.txt',
          );
          if (!await mapping.exists() || await mapping.length() == 0) {
            throw StateError(
              'Expected production-equivalent R8 mapping for release-smoke',
            );
          }
          mappingHash = await _digest(mapping);
        }
        final hash = await _digest(apk);
        if (await _revision() != revision)
          throw StateError('Build input changed');
        await lease.requireActive();
        await receipt.writeAsString(
          jsonEncode({
            ...identity,
            'sha256': hash,
            if (mappingHash != null) 'r8MappingSha256': mappingHash,
          }),
          flush: true,
        );
        stdout.writeln('Built isolated $suite $revision $hash');
      },
    );
    return;
  }

  final android =
      Platform.environment['ANDROID_HOME'] ??
      Platform.environment['ANDROID_SDK_ROOT'];
  if (android == null || android.isEmpty) throw StateError('Set ANDROID_HOME');
  final hash = await _digest(apk);
  String? mappingHash;
  if (isReleaseSmoke) {
    final existingReceipt =
        jsonDecode(await receipt.readAsString()) as Map<String, dynamic>;
    final raw = existingReceipt['r8MappingSha256'];
    if (raw is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(raw)) {
      throw StateError(
        'Release-smoke candidate missing production-equivalent R8 mapping receipt',
      );
    }
    mappingHash = raw;
  }
  final input = jsonEncode({
    ...identity,
    'sha256': hash,
    if (mappingHash != null) 'r8MappingSha256': mappingHash,
  });
  Future<void> validate() async {
    if (await _revision() != revision ||
        await receipt.readAsString() != input ||
        await _digest(apk) != hash)
      throw StateError('Stale or changed QA candidate');
  }

  await validate();
  final run = await output.createTemp('run-');
  final protection = File('${run.path}/protection.json');
  final log = File('${run.path}/driver.log').openWrite();
  try {
    late Map<String, dynamic> result;
    if (isReleaseSmoke) {
      result = await executeQaReleaseSmoke(
        flutterRoot: sdk,
        androidSdk: android,
        serial: args.last,
        apk: apk,
        expectedSha256: hash,
        package: _package,
        client: Directory('client').absolute.path,
        log: log,
        protectionReceipt: protection,
        validateContext: validate,
      );
      await File('${run.path}/$report-results.json')
          .writeAsString(jsonEncode(result), flush: true);
    } else {
      final code = await executeQaDriver(
        flutterRoot: sdk,
        androidSdk: android,
        serial: args.last,
        apk: apk,
        expectedSha256: hash,
        package: _package,
        driver: driver,
        client: Directory('client').absolute.path,
        log: log,
        protectionReceipt: protection,
        validateContext: validate,
        environment: {'WOWGALLERY_QA_OUTPUT': run.absolute.path},
      );
      if (code != 0) throw StateError('Device QA driver exited with $code');
      result = Map<String, dynamic>.from(
        jsonDecode(
          await File('${run.path}/$report-results.json').readAsString(),
        ) as Map,
      );
    }
    await validate();
    final protected = jsonDecode(await protection.readAsString());
    if (result['suite'] != report ||
        result['completed'] != true ||
        (suite == 'smoke' && result['pluginRemoval'] != true) ||
        ((suite == 'smoke' || suite == 'release-smoke') &&
            (result['creatorWorker'] != true ||
                result['d4rtBridge'] != true ||
                result['secureStorage'] != true ||
                result['webviewInit'] != true)) ||
        protected['unchanged'] != true) {
      throw StateError('Suite or protection proof incomplete: $result');
    }
    await File('${run.path}/verified.json').writeAsString(input, flush: true);
    stdout.writeln('Verified isolated $suite ${run.path}');
  } finally {
    await log.close();
  }
}
