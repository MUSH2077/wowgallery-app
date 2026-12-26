import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'qa_network.dart';
export 'qa_network.dart';

const productionPackage = 'io.wowgallery.wowgallery';
const qaPackages = {'$productionPackage.qa', '$productionPackage.benchmark'};
const qaReleaseFailureLogMaxBytes = 64 * 1024;
// Host-only marker for a bounded diagnostic process whose output was cut short.
const qaDiagnosticOutputLimitExitCode = -1000;

class QaApkIdentity {
  QaApkIdentity._(this.package, this.component);
  final String package;
  final String component;

  static QaApkIdentity parse(String badging, String expected) {
    if (!qaPackages.contains(expected)) {
      throw ArgumentError('Only declared QA packages may be tested');
    }
    final packages = RegExp(
      r"^package: name='([^']+)'",
      multiLine: true,
    ).allMatches(badging).toList();
    final activity = RegExp(
      r"^launchable-activity: name='([\w.$]+)'",
      multiLine: true,
    ).firstMatch(badging)?.group(1);
    if (packages.length != 1 ||
        packages.single.group(1) != expected ||
        activity == null) {
      throw StateError(
        'APK identity/activity does not match the declared QA package',
      );
    }
    return QaApkIdentity._(expected, '$expected/$activity');
  }
}

typedef AdbExecutor = Future<ProcessResult> Function(List<String> arguments);

/// All device mutations in integration runs pass this allowlist. There is no
/// uninstall, clear-data, arbitrary shell, exec-in, or installation retry path.
class GuardedQaAdb {
  GuardedQaAdb({required this.package, required AdbExecutor execute})
    : _execute = execute {
    if (!qaPackages.contains(package))
      throw ArgumentError('Undeclared QA package');
  }
  final String package;
  final AdbExecutor _execute;
  String? _approvedApk;
  String? _component;
  final Set<String> _forwards = {};

  Future<ProcessResult> run(List<String> args) async {
    final encoded = jsonEncode(args);
    bool same(List<String> expected) => encoded == jsonEncode(expected);
    final allowed =
        same(['get-state']) ||
        same(['shell', 'dumpsys', '-t', '5', 'connectivity']) ||
        same(['shell', 'pm', 'path', productionPackage]) ||
        same(['shell', 'dumpsys', 'package', productionPackage]) ||
        same(['shell', 'pidof', package]) ||
        same([
          'shell',
          'settings',
          'get',
          'global',
          'always_finish_activities',
        ]) ||
        same(['shell', 'dumpsys', 'meminfo', package]) ||
        same(['shell', 'dumpsys', 'activity', 'exit-info', package]) ||
        same(['shell', 'am', 'force-stop', package]) ||
        (_approvedApk != null && same(['install', '-r', _approvedApk!])) ||
        (_component != null &&
            same([
              'shell',
              'am',
              'start',
              '-n',
              _component!,
              '--ez',
              'enable-dart-profiling',
              'true',
              '--ez',
              'enable-checked-mode',
              'true',
              '--ez',
              'verify-entry-points',
              'true',
            ])) ||
        (args.length == 3 &&
            args[0] == 'shell' &&
            args[1] == 'sha256sum' &&
            RegExp(r'^/data/app/[A-Za-z0-9_~=/+.-]+/base\.apk$')
                .hasMatch(args[2])) ||
        (args.length == 5 &&
            args[0] == 'logcat' &&
            args[1] == '-d' &&
            RegExp(r'^--pid=[1-9]\d*$').hasMatch(args[2]) &&
            args[3] == '-s' &&
            args[4] == 'flutter:I') ||
        (args.length == 3 &&
            args[0] == 'forward' &&
            args[1] == 'tcp:0' &&
            _tcp(args[2])) ||
        (args.length == 3 &&
            args[0] == 'forward' &&
            args[1] == '--remove' &&
            _forwards.contains(args[2]));
    if (!allowed) throw StateError('QA device command denied before execution');
    return _execute(List.unmodifiable(args));
  }

  static bool _tcp(String value) {
    final match = RegExp(r'^tcp:([1-9]\d*)$').firstMatch(value);
    final port = int.tryParse(match?.group(1) ?? '');
    return port != null && port <= 65535;
  }

  Future<String> _checked(List<String> args) async {
    final result = await run(args);
    if (result.exitCode != 0)
      throw StateError(
        'QA device operation failed (${args.take(2).join(' ')}); no uninstall retry',
      );
    return '${result.stdout}';
  }

  /// Read-only telemetry is scoped to this QA identity, never the normal app.
  Future<String> memorySnapshot() =>
      _checked(['shell', 'dumpsys', 'meminfo', package]);

  Future<QaNetworkSnapshot> networkSnapshot() async {
    try {
      return QaNetworkSnapshot.parse(
        await _checked(['shell', 'dumpsys', '-t', '5', 'connectivity']),
      );
    } catch (_) {
      return QaNetworkSnapshot.unavailable('diagnostic_failed');
    }
  }

  /// A fixed, read-only compositor observation during the caller's Pixel lease.
  /// Raw global dumps never leave this method; retain only selected QA surface
  /// format fields and public display numbers, without other layer names.
  Future<Map<String, dynamic>> hdrCompositionSnapshot() async {
    final pid = (await _checked(['shell', 'pidof', package])).trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(pid)) {
      throw StateError('The selected QA process must be running');
    }
    final result = await _execute(const ['shell', 'dumpsys', 'SurfaceFlinger']);
    final raw = '${result.stdout}';
    if (result.exitCode != 0 || raw.length > 8 * 1024 * 1024) {
      throw StateError('Compositor observation unavailable');
    }
    final layers = <String, Map<String, dynamic>>{};
    final display = <String, String>{};
    Map<String, dynamic>? active;
    Map<String, dynamic>? activeOutput;
    String? regionKey;
    var regionRemaining = 0;
    var layerIndent = -1;
    var inDisplay = false;
    final layerHeader = RegExp(r'^\s*(?:[+*-]\s*)?(?:Output\s+)?Layer\b');
    final field = RegExp(
      r'\b(dataspace|composition type|colorMode|renderIntent|displayBrightnessNits|sdrWhitePointNits|isVisible|forceClientComposition|whitePointNits|dimmingRatio|parentId)\s*[:=]\s*([A-Za-z0-9_.:+\-]+)',
      caseSensitive: false,
    );
    for (final line in const LineSplitter().convert(raw)) {
      if (layerHeader.hasMatch(line)) {
        inDisplay = false;
        active = null;
        activeOutput = null;
        regionKey = null;
        regionRemaining = 0;
        if (RegExp(
              '(?<![A-Za-z0-9_.])${RegExp.escape(package)}(?![A-Za-z0-9_.])',
            ).hasMatch(line) &&
            line.contains('SurfaceView')) {
          final id =
              RegExp(r'#([0-9]+)').firstMatch(line)?.group(1) ??
              RegExp(r'Layer\s+\[?([0-9]+)\b').firstMatch(line)?.group(1);
          if (id == null) continue;
          active = layers.putIfAbsent(id, () => {'layerId': id});
          active['blast'] = line.contains('(BLAST)');
          active['background'] = line.contains('Background for ');
          layerIndent = line.length - line.trimLeft().length;
          if (line.contains('Output Layer')) {
            activeOutput = <String, dynamic>{};
            (active.putIfAbsent(
              'outputs',
              () => <Map<String, dynamic>>[],
            ) as List).add(activeOutput);
          }
        }
        continue;
      }
      if (active != null &&
          line.trim().isNotEmpty &&
          line.length - line.trimLeft().length <= layerIndent) {
        active = null;
        activeOutput = null;
        regionKey = null;
      }
      if (RegExp(r'^\s*(Display|Output)\b').hasMatch(line)) {
        active = null;
        activeOutput = null;
        inDisplay = true;
      }
      // Keep base state and overrides separate: a non-null override buffer
      // selects its own HWC dataspace; a null override leaves the base intact.
      final state = line.split(' override ').first;
      for (final match in field.allMatches(state)) {
        final key = match[1]!, value = match[2]!;
        if (active != null) (activeOutput ?? active)[key] = value;
        if (inDisplay) display[key] = value;
      }
      if (active == null) continue;
      if (activeOutput != null) {
        final overrideBuffer = RegExp(r'\boverride buffer=(0x[0-9a-fA-F]+|0)\b')
            .firstMatch(line)
            ?.group(1);
        final overrideDataspace = RegExp(
          r'\boverride dataspace=([A-Za-z0-9_]+)',
        ).firstMatch(line)?.group(1);
        final overrideFrame = RegExp(r'\boverride display frame=(\[[-0-9 ]+\])')
            .firstMatch(line)
            ?.group(1);
        if (overrideBuffer != null) {
          final nonNull = !RegExp(r'^(0|0x0+)$').hasMatch(overrideBuffer);
          activeOutput['overrideBuffer'] = overrideBuffer;
          activeOutput['overrideActive'] = nonNull;
          final effective = nonNull
              ? overrideDataspace
              : activeOutput['dataspace'];
          if (effective != null) activeOutput['effectiveDataspace'] = effective;
        }
        if (overrideDataspace != null)
          activeOutput['overrideDataspace'] = overrideDataspace;
        if (overrideFrame != null)
          activeOutput['overrideDisplayFrame'] = overrideFrame;
      }
      final buffer = RegExp(r'\bbuffer=([0-9]+)\s+frame=([0-9]+)')
          .firstMatch(state);
      if (buffer != null) {
        active['bufferId'] = buffer[1];
        active['frame'] = int.parse(buffer[2]!);
      }
      for (final key in ['bounds', 'displayFrame', 'sourceCrop']) {
        final value = RegExp(
          '\\b$key\\s*[:=]\\s*(\\{[-0-9., ]+\\}|\\[[-0-9., ]+\\]|Rect\\([-0-9., ]+\\))',
        ).firstMatch(state)?.group(1);
        if (value != null) (activeOutput ?? active)[key] = value;
      }
      final region = RegExp(
        r'^\s*Region (output )?visibleRegion\b.*\bcount=([0-9]+)\)',
      ).firstMatch(line);
      if (activeOutput != null && region != null) {
        regionKey = region[1] == null ? 'visibleRegion' : 'outputVisibleRegion';
        regionRemaining = int.parse(region[2]!);
        if (regionRemaining > 4096) throw StateError('Invalid QA region size');
        activeOutput[regionKey] = <List<int>>[];
      } else if (regionKey != null && regionRemaining > 0) {
        final rect = RegExp(
          r'^\s*\[\s*(-?[0-9]+),\s*(-?[0-9]+),\s*(-?[0-9]+),\s*(-?[0-9]+)\]\s*$',
        ).firstMatch(line);
        if (rect == null) {
          regionKey = null;
        } else {
          (activeOutput![regionKey] as List).add([
            for (var i = 1; i <= 4; i++) int.parse(rect[i]!),
          ]);
          regionRemaining--;
        }
      }
    }
    return {
      'qaPackage': package,
      'layers': layers.values.toList(),
      'display': display,
      'available': layers.values.any(
        (layer) =>
            layer.containsKey('dataspace') || layer.containsKey('outputs'),
      ),
      // Interpretation of actual device output is a separate acceptance step.
      'hdrOutputAccepted': false,
    };
  }

  Future<Map<String, String>> productionFingerprint() async {
    final pathOutput = (await _checked([
      'shell',
      'pm',
      'path',
      productionPackage,
    ])).trim();
    if (pathOutput.isEmpty) return {'installed': 'false'};
    if (!pathOutput.startsWith('package:') || pathOutput.contains('\n')) {
      throw StateError('Cannot verify production APK path');
    }
    final path = pathOutput.substring('package:'.length);
    final digest = (await _checked(['shell', 'sha256sum', path]))
        .split(RegExp(r'\s+'))
        .first;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest))
      throw StateError('Cannot verify production APK hash');
    final dump = await _checked([
      'shell',
      'dumpsys',
      'package',
      productionPackage,
    ]);
    final fingerprint = <String, String>{'apk': digest, 'path': path};
    for (final key in [
      'firstInstallTime',
      'lastUpdateTime',
      'versionName',
      'versionCode',
    ]) {
      final value = RegExp('$key=([^\r\n]+)').firstMatch(dump)?.group(1);
      if (value == null) throw StateError('Missing production metadata: $key');
      fingerprint[key] = value.trim();
    }
    return fingerprint;
  }

  Future<void> _install(File apk, QaApkIdentity identity, String hash) async {
    if (identity.package != package ||
        sha256.convert(await apk.readAsBytes()).toString() != hash) {
      throw StateError('QA APK changed after verification');
    }
    _approvedApk = apk.path;
    _component = identity.component;
    try {
      await _checked(['install', '-r', apk.path]);
    } finally {
      _approvedApk = null;
    }
  }

  Future<Uri> _startAndConnect(Duration timeout) async {
    await _checked(['shell', 'am', 'force-stop', package]);
    await _checked([
      'shell',
      'am',
      'start',
      '-n',
      _component!,
      '--ez',
      'enable-dart-profiling',
      'true',
      '--ez',
      'enable-checked-mode',
      'true',
      '--ez',
      'verify-entry-points',
      'true',
    ]);
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final result = await run(['shell', 'pidof', package]);
      final pid = '${result.stdout}'.trim();
      if (RegExp(r'^[1-9]\d*$').hasMatch(pid)) {
        final log = await _checked([
          'logcat',
          '-d',
          '--pid=$pid',
          '-s',
          'flutter:I',
        ]);
        final services = RegExp(
          r'The Dart VM service is listening on (http://127\.0\.0\.1:\d+/[^\s]*)',
        ).allMatches(log).toList();
        if (services.isNotEmpty) {
          final uri = Uri.parse(services.last.group(1)!);
          if ((await _checked(['shell', 'pidof', package])).trim() != pid) {
            throw StateError('QA process changed while connecting');
          }
          final port = (await _checked(['forward', 'tcp:0', 'tcp:${uri.port}']))
              .trim();
          if (!_tcp('tcp:$port'))
            throw StateError('Invalid allocated QA forward');
          _forwards.add('tcp:$port');
          return uri.replace(port: int.parse(port));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException(
      'QA VM service unavailable; no fallback to flutter drive',
    );
  }

  Future<Map<String, dynamic>> _startAndCollectReleaseSmoke(
    Duration timeout,
  ) async {
    if (_component == null) {
      throw StateError('Install an approved QA APK before starting it');
    }
    await _checked(['shell', 'am', 'force-stop', package]);
    await _checked([
      'shell',
      'am',
      'start',
      '-n',
      _component!,
      '--ez',
      'enable-dart-profiling',
      'true',
      '--ez',
      'enable-checked-mode',
      'true',
      '--ez',
      'verify-entry-points',
      'true',
    ]);
    const marker = 'WOWGALLERY_RELEASE_SMOKE_RESULT:';
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final pid = (await run(['shell', 'pidof', package])).stdout
          .toString()
          .trim()
          .split(RegExp(r'\s+'))
          .first;
      if (RegExp(r'^[1-9]\d*$').hasMatch(pid)) {
        final logs = await run([
          'logcat',
          '-d',
          '--pid=$pid',
          '-s',
          'flutter:I',
        ]);
        for (final line in '${logs.stdout}'.split('\n')) {
          final index = line.indexOf(marker);
          if (index >= 0) {
            final payload = line.substring(index + marker.length).trim();
            return Map<String, dynamic>.from(jsonDecode(payload) as Map);
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw TimeoutException(
      'QA release-smoke result unavailable before timeout',
    );
  }

  Future<void> _cleanup() async {
    try {
      await _checked(['shell', 'am', 'force-stop', package]);
    } finally {
      for (final forward in _forwards.toList()) {
        await _checked(['forward', '--remove', forward]);
        _forwards.remove(forward);
      }
    }
  }
}

typedef QaCommand = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);
typedef QaDriver = Future<int> Function(Uri service);

/// Uses the official Dart driver against an existing QA process. Flutter tools
/// never receive authority to install, stop, or uninstall an application.
Future<int> runQaDriver({
  required File apk,
  String? expectedSha256,
  required String package,
  required String aapt,
  required GuardedQaAdb device,
  required QaCommand command,
  required QaDriver driver,
  Duration connectionTimeout = const Duration(seconds: 30),
  Future<void> Function(Map<String, String> before, Map<String, String> after)?
  onProductionCheck,
}) async {
  if (!qaPackages.contains(package) || device.package != package) {
    throw ArgumentError('QA package mismatch');
  }
  final temporary = await Directory.systemTemp.createTemp('wowgallery-qa-');
  Map<String, String>? before;
  var installAttempted = false;

  try {
    final snapshot = await apk.copy('${temporary.path}/verified.apk');
    final hash = sha256.convert(await snapshot.readAsBytes()).toString();
    if (expectedSha256 != null && hash != expectedSha256) {
      throw StateError('Candidate changed before the install snapshot');
    }
    final badging = await command(aapt, ['dump', 'badging', snapshot.path]);
    if (badging.exitCode != 0)
      throw StateError('APK manifest inspection failed');
    final identity = QaApkIdentity.parse('${badging.stdout}', package);
    if ((await device._checked(['get-state'])).trim() != 'device')
      throw StateError('QA device unavailable');
    before = await device.productionFingerprint();
    installAttempted = true;
    await device._install(snapshot, identity, hash);
    final service = await device._startAndConnect(connectionTimeout);
    return await driver(service);
  } finally {
    try {
      if (installAttempted) {
        await device._cleanup();
      }
    } finally {
      try {
        if (before != null) {
          final after = await device.productionFingerprint();
          await onProductionCheck?.call(before, after);
          if (jsonEncode(before) != jsonEncode(after)) {
            throw StateError(
              'Production app changed during QA; stop and investigate without automatic restoration',
            );
          }
        }
      } finally {
        await temporary.delete(recursive: true);
      }
    }
  }
}

/// Runs a production-equivalent Release R8 AOT smoke APK on the isolated QA
/// package and returns its structured JSON result while preserving production
/// fingerprint checks.
Future<Map<String, dynamic>> runQaReleaseSmoke({
  required File apk,
  String? expectedSha256,
  required String package,
  required String aapt,
  required GuardedQaAdb device,
  required QaCommand command,
  Duration timeout = const Duration(seconds: 90),
  Future<void> Function(Map<String, String> before, Map<String, String> after)?
  onProductionCheck,
}) async {
  if (!qaPackages.contains(package) || device.package != package) {
    throw ArgumentError('QA package mismatch');
  }
  final temporary = await Directory.systemTemp.createTemp('wowgallery-qa-');
  Map<String, String>? before;
  var installAttempted = false;

  try {
    final snapshot = await apk.copy('${temporary.path}/verified.apk');
    final hash = sha256.convert(await snapshot.readAsBytes()).toString();
    if (expectedSha256 != null && hash != expectedSha256) {
      throw StateError('Candidate changed before the install snapshot');
    }
    final badging = await command(aapt, ['dump', 'badging', snapshot.path]);
    if (badging.exitCode != 0)
      throw StateError('APK manifest inspection failed');
    final identity = QaApkIdentity.parse('${badging.stdout}', package);
    if ((await device._checked(['get-state'])).trim() != 'device')
      throw StateError('QA device unavailable');
    before = await device.productionFingerprint();
    installAttempted = true;
    await device._install(snapshot, identity, hash);
    return await device._startAndCollectReleaseSmoke(timeout);
  } finally {
    try {
      if (installAttempted) {
        await device._cleanup();
      }
    } finally {
      try {
        if (before != null) {
          final after = await device.productionFingerprint();
          await onProductionCheck?.call(before, after);
          if (jsonEncode(before) != jsonEncode(after)) {
            throw StateError(
              'Production app changed during QA; stop and investigate without automatic restoration',
            );
          }
        }
      } finally {
        await temporary.delete(recursive: true);
      }
    }
  }
}
