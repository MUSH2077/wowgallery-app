import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'qa_device.dart';
import '../dev_execution/resource_queue.dart';

/// A policy receipt, not a connectivity observation or a passing network test.
const operatorManagedQaNetwork = <String, Object?>{
  'policy': 'operatorManaged',
  'observed': false,
  'automaticNetworkChecks': false,
  'separateServicePreflight': false,
};

Future<int> executeQaDriver({
  required String flutterRoot,
  required String androidSdk,
  required String serial,
  required File apk,
  required String expectedSha256,
  required String package,
  required String driver,
  required String client,
  required IOSink log,
  File? protectionReceipt,
  File? networkReceipt,
  Map<String, String> environment = const {},
  Duration timeout = const Duration(minutes: 30),
  required Future<void> Function() validateContext,
}) async {
  if (!const {
        'test_driver/smoke_driver.dart',
        'test_driver/download_commit_driver.dart',
      }.contains(driver) ||
      package != '$productionPackage.qa')
    throw ArgumentError('Only registered isolated suites are supported');
  return withPixelLease(
    checkout: Directory(client).parent,
    serial: serial,
    action: (lease) async {
      await lease.requireActive();
      await validateContext();
      final selectedNetworkReceipt =
          networkReceipt ??
          (protectionReceipt == null
              ? null
              : File('${protectionReceipt.path}.network.json'));
      if (selectedNetworkReceipt != null &&
          await selectedNetworkReceipt.exists()) {
        throw StateError('Use a new network receipt file');
      }
      log.writeln(
        'Pixel resource lease: ${lease.id}; queued ${lease.waited.inMilliseconds} ms',
      );
      final result = await _executeQaDriver(
        flutterRoot: flutterRoot,
        androidSdk: androidSdk,
        serial: serial,
        apk: apk,
        expectedSha256: expectedSha256,
        package: package,
        driver: driver,
        client: client,
        log: log,
        protectionReceipt: protectionReceipt,
        networkReceipt: selectedNetworkReceipt,
        environment: environment,
        timeout: timeout,
        lease: lease,
      );
      await lease.requireActive();
      return result;
    },
  );
}

/// Runs the production-equivalent Release R8 AOT smoke suite under the shared
/// Pixel lease and production protection checks.
Future<Map<String, dynamic>> executeQaReleaseSmoke({
  required String flutterRoot,
  required String androidSdk,
  required String serial,
  required File apk,
  required String expectedSha256,
  required String package,
  required String client,
  required IOSink log,
  File? protectionReceipt,
  File? networkReceipt,
  Duration timeout = const Duration(seconds: 90),
  required Future<void> Function() validateContext,
}) async {
  if (package != '$productionPackage.qa') {
    throw ArgumentError('Only registered isolated QA package is supported');
  }
  return withPixelLease(
    checkout: Directory(client).parent,
    serial: serial,
    action: (lease) async {
      await lease.requireActive();
      await validateContext();
      final selectedNetworkReceipt =
          networkReceipt ??
          (protectionReceipt == null
              ? null
              : File('${protectionReceipt.path}.network.json'));
      if (selectedNetworkReceipt != null &&
          await selectedNetworkReceipt.exists()) {
        throw StateError('Use a new network receipt file');
      }
      log.writeln(
        'Pixel resource lease: ${lease.id}; queued ${lease.waited.inMilliseconds} ms',
      );
      final root = Directory(client).parent;
      final pinned = (await File(
        '${root.path}/.flutter-version',
      ).readAsString()).trim();
      final version = jsonDecode(
        await File('$flutterRoot/bin/cache/flutter.version.json')
            .readAsString(),
      ) as Map;
      if (version['frameworkVersion'] != pinned) {
        throw StateError('Pinned Flutter SDK required');
      }
      if (!RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(serial)) {
        throw ArgumentError('Explicit device serial required');
      }
      final suffix = Platform.isWindows ? '.exe' : '';
      final adb = '$androidSdk/platform-tools/adb$suffix';
      final buildTools = await Directory('$androidSdk/build-tools')
          .list()
          .where((entry) => entry is Directory)
          .toList();
      buildTools.sort((a, b) => b.path.compareTo(a.path));
      File? aapt;
      for (final dir in buildTools) {
        final candidate = File('${dir.path}/aapt$suffix');
        if (await candidate.exists()) {
          aapt = candidate;
          break;
        }
      }
      if (aapt == null) {
        throw StateError('Android manifest inspector unavailable');
      }
      final device = GuardedQaAdb(
        package: package,
        execute: (arguments) async {
          await lease.requireActive();
          return Process.run(adb, ['-s', serial, ...arguments]);
        },
      );
      final networkPolicy = {
        ...operatorManagedQaNetwork,
        'device': serial,
        'qaPackage': package,
        'resourceLease': lease.id,
      };
      log.writeln('QA network policy: ${jsonEncode(networkPolicy)}');
      await selectedNetworkReceipt?.writeAsString(
        jsonEncode(networkPolicy),
        flush: true,
      );
      final result = await runQaReleaseSmoke(
        apk: apk,
        expectedSha256: expectedSha256,
        package: package,
        aapt: aapt.path,
        device: device,
        command: (executable, arguments) => Process.run(executable, arguments),
        timeout: timeout,
        onProductionCheck: (before, after) async {
          await protectionReceipt?.writeAsString(
            jsonEncode({
              'qaPackage': package,
              'device': serial,
              'resourceLease': lease.id,
              'before': before,
              'after': after,
              'unchanged': jsonEncode(before) == jsonEncode(after),
            }),
            flush: true,
          );
        },
      );
      await lease.requireActive();
      return result;
    },
  );
}

Future<int> _executeQaDriver({
  required String flutterRoot,
  required String androidSdk,
  required String serial,
  required File apk,
  required String expectedSha256,
  required String package,
  required String driver,
  required String client,
  required IOSink log,
  required ResourceLease lease,
  File? protectionReceipt,
  File? networkReceipt,
  Map<String, String> environment = const {},
  Duration timeout = const Duration(minutes: 30),
}) async {
  final root = Directory(client).parent;
  final pinned = (await File(
    '${root.path}/.flutter-version',
  ).readAsString()).trim();
  final version = jsonDecode(
    await File('$flutterRoot/bin/cache/flutter.version.json').readAsString(),
  ) as Map;
  if (version['frameworkVersion'] != pinned)
    throw StateError('Pinned Flutter SDK required');
  final resolvedDriver = await File('$client/$driver').resolveSymbolicLinks();
  final driverRoot = await Directory('$client/test_driver')
      .resolveSymbolicLinks();
  if (!resolvedDriver.startsWith('$driverRoot${Platform.pathSeparator}') ||
      !resolvedDriver.endsWith('.dart')) {
    throw ArgumentError('Driver must be inside client/test_driver');
  }
  if (!RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(serial))
    throw ArgumentError('Explicit device serial required');
  final suffix = Platform.isWindows ? '.exe' : '';
  final adb = '$androidSdk/platform-tools/adb$suffix';
  final buildTools = await Directory('$androidSdk/build-tools')
      .list()
      .where((entry) => entry is Directory)
      .toList();
  buildTools.sort((a, b) => b.path.compareTo(a.path));
  final aapts = buildTools.map((dir) => File('${dir.path}/aapt$suffix'));
  File? aapt;
  for (final candidate in aapts) {
    if (await candidate.exists()) {
      aapt = candidate;
      break;
    }
  }
  if (aapt == null) throw StateError('Android manifest inspector unavailable');
  String? lastPid, lastStartupLog;
  final device = GuardedQaAdb(
    package: package,
    execute: (arguments) async {
      await lease.requireActive();
      final result = await Process.run(adb, ['-s', serial, ...arguments]);
      if (arguments.length == 3 &&
          arguments[0] == 'shell' &&
          arguments[1] == 'pidof' &&
          arguments[2] == package) {
        final pid = '${result.stdout}'.trim();
        if (pid != lastPid) {
          log.writeln('QA startup PID: ${pid.isEmpty ? "not running" : pid}');
          lastPid = pid;
        }
      } else if (arguments.first == 'logcat') {
        final value = '${result.stdout}';
        if (value != lastStartupLog) {
          final offset = value.length > 8000 ? value.length - 8000 : 0;
          log.writeln('QA startup log:\n${value.substring(offset)}');
          lastStartupLog = value;
        }
      }
      return result;
    },
  );
  final networkPolicy = {
    ...operatorManagedQaNetwork,
    'device': serial,
    'qaPackage': package,
    'resourceLease': lease.id,
  };
  log.writeln('QA network policy: ${jsonEncode(networkPolicy)}');
  await networkReceipt?.writeAsString(jsonEncode(networkPolicy), flush: true);
  return runQaDriver(
    apk: apk,
    expectedSha256: expectedSha256,
    package: package,
    aapt: aapt.path,
    device: device,
    command: (executable, arguments) => Process.run(executable, arguments),
    onProductionCheck: (before, after) async {
      await protectionReceipt?.writeAsString(
        jsonEncode({
          'qaPackage': package,
          'device': serial,
          'resourceLease': lease.id,
          'resourceWaitMs': lease.waited.inMilliseconds,
          'before': before,
          'after': after,
          'unchanged': jsonEncode(before) == jsonEncode(after),
        }),
      );
    },
    driver: (service) async {
      final child = await Process.start(
        '$flutterRoot/bin/cache/dart-sdk/bin/dart$suffix',
        [resolvedDriver],
        workingDirectory: client,
        environment: {
          ...environment,
          'VM_SERVICE_URL': service.toString(),
          'WOWGALLERY_QA_SERIAL': serial,
          'WOWGALLERY_QA_ANDROID_SDK': androidSdk,
          'WOWGALLERY_QA_PACKAGE': package,
        },
      );
      final output = Future.wait([
        child.stdout.transform(utf8.decoder).forEach(log.write),
        child.stderr.transform(utf8.decoder).forEach(log.write),
      ]);
      return waitForQaDriverExit(
        child,
        output,
        timeout: timeout,
        quarantine: () =>
            lease.quarantine('QA driver exit/output could not be confirmed'),
      );
    },
  );
}

/// Captures at most the fixed byte budget while the child is producing output.
/// Overflow requests termination immediately; exit and both pipes still settle.
Future<ProcessResult> collectBoundedQaDiagnostic(
  Process child, {
  required Future<void> Function() quarantine,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final stdoutBytes = BytesBuilder(copy: false);
  final stderrBytes = BytesBuilder(copy: false);
  var retained = 0, overflow = false;
  void accept(List<int> data, BytesBuilder target) {
    final remaining = qaReleaseFailureLogMaxBytes - retained;
    final count = data.length < remaining ? data.length : remaining;
    if (count > 0) {
      target.add(Uint8List.fromList(data.take(count).toList()));
      retained += count;
    }
    if (count != data.length && !overflow) {
      overflow = true;
      child.kill();
    }
  }

  final drained = Future.wait([
    child.stdout.forEach((data) => accept(data, stdoutBytes)),
    child.stderr.forEach((data) => accept(data, stderrBytes)),
  ]);
  final code = await waitForQaDriverExit(
    child,
    drained,
    timeout: timeout,
    quarantine: quarantine,
  );
  return ProcessResult(
    child.pid,
    overflow ? qaDiagnosticOutputLimitExitCode : code,
    utf8.decode(stdoutBytes.takeBytes(), allowMalformed: true),
    utf8.decode(stderrBytes.takeBytes(), allowMalformed: true),
  );
}

/// A kill request is not proof that the driver has stopped using its device.
Future<int> waitForQaDriverExit(
  Process child,
  Future<dynamic> output, {
  required Duration timeout,
  required Future<void> Function() quarantine,
}) async {
  StreamSubscription<ProcessSignal>? interrupt;
  final settled = Future.wait<dynamic>([child.exitCode, output]);
  try {
    interrupt = ProcessSignal.sigint.watch().listen((_) => child.kill());
    final result = await settled.timeout(
      timeout,
      onTimeout: () {
        child.kill();
        throw TimeoutException('QA driver timed out');
      },
    );
    return result.first as int;
  } finally {
    await interrupt?.cancel();
    child.kill();
    try {
      await settled.timeout(const Duration(seconds: 15));
    } catch (_) {
      await quarantine();
      throw StateError(
        'Driver shutdown is uncertain; Pixel reservation retained',
      );
    }
  }
}
