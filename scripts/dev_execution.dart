import 'dart:convert';
import 'dart:io';

import 'dev_execution/resource_queue.dart';
import 'dev_execution/retention.dart';

/// Public checks and isolated smoke. Restricted compatibility and device
/// suites produce separate receipts before final acceptance.
Future<void> main(List<String> args) async {
  if (args.isNotEmpty && args.first == 'disk-preview') {
    if ((args.length != 2 && args.length != 3) || args[1] != '--retention') {
      throw ArgumentError('Expected disk-preview --retention [REPOSITORY]');
    }
    final repository = args.length == 3
        ? Directory(args.last).absolute
        : File.fromUri(Platform.script).parent.parent;
    stdout.writeln(
      const JsonEncoder.withIndent('  ')
          .convert(await retentionPreview(repository)),
    );
    return;
  }
  if (args.isEmpty ||
      !{
        'prepare',
        'check-format',
        'verify',
        'qa-build',
        'qa-run',
        'plugins',
      }.contains(args.first)) {
    throw ArgumentError(
      'Expected prepare | check-format | verify | qa-build SUITE | qa-run SUITE SERIAL | plugins PATH | disk-preview --retention [REPOSITORY]',
    );
  }
  final command = args.first;
  final length = switch (command) {
    'qa-run' => 3,
    'qa-build' || 'plugins' => 2,
    _ => 1,
  };
  if (args.length != length) throw ArgumentError('Unexpected arguments');
  final host = File.fromUri(Platform.script).parent.parent;
  final checkout = command == 'plugins' ? Directory(args.last).absolute : host;
  final client = Directory('${checkout.path}/client');
  // Hosted CI runs this read-only check without a workstation resource queue.
  if (command == 'check-format') {
    await _run(client, _dart, _formatCheck);
    return;
  }
  final queue = await ResourceQueue.forRepository(checkout);
  if (command == 'plugins' &&
      (await ResourceQueue.forRepository(host)).directory.path !=
          queue.directory.path) {
    throw StateError('Both checkouts must share the same resource queue');
  }
  if (command == 'qa-run' || command == 'qa-build') {
    await _run(host, _dart, [
      ..._packages,
      'scripts/android/isolated.dart',
      ...args,
    ]);
    return;
  }
  final lane = Platform.environment['WOWGALLERY_LANE'] ?? 'a';
  if (!{'a', 'b'}.contains(lane)) throw ArgumentError('Expected lane a or b');
  await queue.withResources(
    {'host:$lane', await ResourceQueue.checkoutResource(checkout)},
    label: 'public-$command',
    action: (lease) async {
      final sdk = _flutterRoot();
      final pinned = File('${checkout.path}/.flutter-version')
          .readAsStringSync()
          .trim();
      if (jsonDecode(
            File('$sdk/bin/cache/flutter.version.json').readAsStringSync(),
          )['frameworkVersion'] !=
          pinned) {
        throw StateError('Use Flutter $pinned');
      }
      final flutter = '$sdk/bin/flutter${Platform.isWindows ? ".bat" : ""}';
      Future<void> step(
        String executable,
        List<String> arguments, {
        Directory? cwd,
      }) async {
        await lease.requireActive();
        await _run(cwd ?? checkout, executable, arguments);
        await lease.requireActive();
      }

      if (command == 'plugins') {
        await step(Platform.isWindows ? 'python' : 'python3', [
          '-I',
          'scripts/check_sdk_snapshot.py',
          '--peer',
          host.path,
        ]);
        await step(_dart, ['pub', 'get', '--enforce-lockfile']);
        await step(_dart, ['analyze', 'scripts']);
        await step(_dart, ['scripts/build_source_plugins.dart', '--check']);
        for (final script in [
          'catalog_contract',
          'check_release',
          'check_admission',
        ]) {
          await step(_dart, ['scripts/$script.dart']);
        }
        await step('git', ['diff', '--exit-code', '--stat']);
        return;
      }
      if (command == 'prepare') {
        await step(flutter, ['pub', 'get', '--enforce-lockfile'], cwd: client);
        await step(flutter, ['gen-l10n'], cwd: client);
        for (final script in [
          'build_source_plugins',
          'embed_source_plugins',
          'generate_host_messages',
        ]) {
          await step(_dart, [..._packages, 'scripts/$script.dart']);
        }
        await step('git', ['diff', '--exit-code', '--stat']);
        return;
      }
      await step(Platform.isWindows ? 'python' : 'python3', [
        '-I',
        'scripts/check_sdk_snapshot.py',
      ]);
      await step(_dart, _formatCheck, cwd: client);
      await step(flutter, ['analyze', '--no-pub'], cwd: client);
      await step(flutter, [
        'test',
        '--no-pub',
        '--concurrency=1',
        '-r',
        'expanded',
      ], cwd: client);
      // Keep the Gradle cache available to the other lane during Flutter tests.
      await queue.withResources(
        {'gradle-cache:shared'},
        label: 'public-apks',
        action: (gradle) async {
          final output = await Directory('${host.path}/.qa/public')
              .create(recursive: true);
          for (final mode in ['debug', 'release']) {
            await gradle.requireActive();
            // The build's pub step restores the appropriate Android registrant.
            if (mode == 'debug') {
              await step(flutter, ['build', 'apk', '--debug'], cwd: client);
              await step(
                Platform.isWindows
                    ? '${client.path}/android/gradlew.bat'
                    : './gradlew',
                [':app:testDebugUnitTest', '--max-workers=2'],
                cwd: Directory('${client.path}/android'),
              );
              await gradle.requireActive();
              await step(_dart, [
                ..._packages,
                'scripts/verify_apk_isolation.dart',
                '--mode',
                'debug',
                '--apk',
                'client/build/app/outputs/flutter-apk/app-debug.apk',
                '--output',
                '${output.path}/debug.json',
              ]);
            } else {
              // Do NOT pass --obfuscate while d4rt 0.2.4 plugins are active:
              // d4rt bridges Dart VM internal types via nativeType.toString().
              await step(flutter, [
                'build',
                'apk',
                '--release',
                '--split-per-abi',
                '--target-platform',
                'android-arm64,android-arm',
              ], cwd: client);
              for (final abi in ['arm64-v8a', 'armeabi-v7a']) {
                await gradle.requireActive();
                await step(_dart, [
                  ..._packages,
                  'scripts/verify_apk_isolation.dart',
                  '--mode',
                  'release',
                  '--apk',
                  'client/build/app/outputs/flutter-apk/app-$abi-release.apk',
                  '--output',
                  '${output.path}/release-$abi.json',
                ]);
              }
            }
          }
        },
      );
      await step('git', ['diff', '--exit-code', '--stat']);
      stdout.writeln(
        'Public checks passed. Require separate compatibility and device receipts.',
      );
    },
  );
}

String get _dart => Platform.resolvedExecutable;
const _packages = ['--packages=client/.dart_tool/package_config.json'];
const _formatCheck = [
  'format',
  '--output=none',
  '--set-exit-if-changed',
  'lib',
  'test',
  'benchmark',
  'integration_test',
  'test_driver',
  '../scripts/android',
  '../scripts/dev_execution',
  '../scripts/dev_execution.dart',
];
String _flutterRoot() => File(_dart).parent.parent.parent.parent.parent.path;

Future<void> _run(Directory cwd, String program, List<String> args) async {
  stdout.writeln('$program ${args.join(" ")}');
  final scratch = args.isNotEmpty && args.first == 'test'
      ? await Directory.systemTemp.createTemp('wowgallery-tests-')
      : null;
  try {
    final process = await Process.start(
      program,
      args,
      workingDirectory: cwd.path,
      environment: scratch == null
          ? null
          : {'WOWGALLERY_TEST_SCRATCH': scratch.path},
      runInShell: Platform.isWindows && program.endsWith('.bat'),
      mode: ProcessStartMode.inheritStdio,
    );
    final code = await process.exitCode;
    if (code != 0) throw ProcessException(program, args, 'Check failed', code);
  } finally {
    if (scratch != null && await scratch.exists()) {
      await scratch.delete(recursive: true);
    }
  }
}
