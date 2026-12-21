import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart'
    show Ed25519, Signature, SimplePublicKey, KeyPairType;

import '../client/lib/plugins/distribution_policy.dart';

const _assets = 'assets/flutter_assets/assets/source_plugins/';

// Check the bytes packaged by Android, including the minimal DCE/RPC
// implementation. Update these pins only alongside reviewed notices.
const smbNotices = <String, String>{
  'dart_smb2-BSD-3-Clause.txt':
      '3d980201ca4f6c78fb1a79e85485cd956151b4fdc1275ef196370d97f1b61e6e',
  'libsmb2-COPYING.txt':
      '137e82ca45e22ffeb830326673ed469234732a0573feef0457dccadfe3e15146',
  'libsmb2-DCE-RPC-BSD-2-Clause.txt':
      'd7e7006a651b28ec3bb1c920710194593cce668c13d26532d5fa01d6c3c1abac',
  'libsmb2-LGPL-2.1.txt':
      'dc626520dcd53a22f727af3ee42c770e56c97a64fe3adb063799d8ab032fe551',
};

List<String> smbNoticeViolations(Archive archive) {
  final issues = <String>[];
  for (final entry in smbNotices.entries) {
    final path = 'assets/flutter_assets/assets/licenses/${entry.key}';
    final files = archive.files.where((f) => f.isFile && f.name == path);
    if (files.length != 1 ||
        sha256.convert(files.single.content).toString() != entry.value) {
      issues.add('Missing, duplicate or changed SMB notice ${entry.key}');
    }
  }
  return issues;
}

/// Verify the APK itself, including fallback packages. A correct generated
/// tree cannot rule out stale files in the Android build cache.
Future<void> verifyLibraryPackages(Archive archive) async {
  final expected = <String>{};
  for (final index in ['index.json', 'rollback-index.json']) {
    final path = '$_assets$index';
    expected.add(path);
    final envelope =
        jsonDecode(utf8.decode(archive.findFile(path)!.content)) as Map;
    final key = base64Decode(envelope['publicKey'] as String);
    final public = SimplePublicKey(key, type: KeyPairType.ed25519);
    Future<void> verify(List<int> bytes, String signature) async {
      if (!await Ed25519().verify(
        bytes,
        signature: Signature(base64Decode(signature), publicKey: public),
      )) {
        throw const FormatException('Invalid distribution signature');
      }
    }

    final payload = envelope['payload'] as String;
    await verify(utf8.encode(payload), envelope['signature'] as String);
    final data = jsonDecode(payload) as Map;
    final entries = data['plugins'] as List;
    DistributionPolicy.verifyBase(
      data['publisher'] as String,
      key,
      entries.map((p) => p['id']),
    );
    for (final item in entries) {
      final name = '$_assets${item['url']}';
      if (!expected.add(name)) throw const FormatException('Duplicate package');
      final bytes = archive.findFile(name)!.content;
      await verify(bytes, item['signature'] as String);
      if (sha256.convert(bytes).toString() != item['sha256'])
        throw const FormatException('Package digest mismatch');
      final content = ZipDecoder().decodeBytes(bytes, verify: true);
      final meta = jsonDecode(
        utf8.decode(content.findFile('manifest.json')!.content),
      ) as Map;
      if (content.files.length != 2 ||
          content.findFile('main.dart') == null ||
          meta['id'] != item['id'] ||
          meta['version'] != item['version'] ||
          meta['publisher'] != data['publisher']) {
        throw const FormatException('Package identity mismatch');
      }
    }
  }
  for (final file in archive.files.where(
    (f) => f.isFile && (f.name.startsWith(_assets) || f.name.endsWith('.wgp')),
  )) {
    if (!expected.remove(file.name))
      throw const FormatException('Unlisted plugin asset');
  }
  if (expected.isNotEmpty)
    throw const FormatException('Incomplete base distribution');
}

enum ApkMode { debug, release }

List<String> apkIsolationViolations(
  Archive archive, {
  required ApkMode mode,
  required String applicationId,
  required bool debuggable,
  required Set<String> definedClasses,
  String? manifest,
}) {
  final issues = <String>[];
  if (manifest != null &&
      (RegExp(r'<instrumentation\b').hasMatch(manifest) ||
          manifest.contains('io.wowgallery.release_qa_suite'))) {
    issues.add('Unexpected instrumentation in normal application');
  }
  if (applicationId != 'io.wowgallery.wowgallery') {
    issues.add('Unexpected applicationId: $applicationId');
  }
  if (debuggable != (mode == ApkMode.debug)) {
    issues.add('Unexpected debuggable flag for ${mode.name}');
  }
  final names = archive.files.map((file) => file.name).toSet();
  if (!names.contains('AndroidManifest.xml') ||
      !names.any((name) => RegExp(r'^classes\d*\.dex$').hasMatch(name))) {
    issues.add('Missing manifest or dex payload');
  }
  for (final name in names.where((n) => n.endsWith('.wgp'))) {
    if (!name.startsWith(_assets) ||
        !RegExp(
          r'^packages/(device|webdav|smb)-\d+\.\d+\.\d+-[0-9a-f]{12}\.wgp$',
        ).hasMatch(name.substring(_assets.length))) {
      issues.add('Unexpected external plugin: $name');
    }
  }
  const kernel = 'assets/flutter_assets/kernel_blob.bin';
  final aot = names
      .where((name) => RegExp(r'^lib/[^/]+/libapp\.so$').hasMatch(name))
      .toList();
  if (mode == ApkMode.debug
      ? !names.contains(kernel) || aot.isNotEmpty
      : names.contains(kernel) || aot.isEmpty) {
    issues.add('Unexpected Dart application payload for ${mode.name}');
  }
  const markers = [
    'ext.wowgallery.',
    '/benchmark/real_source_frame_main.dart',
    '/benchmark/fixture_registry.dart',
    '/integration_test/performance_baseline_test.dart',
    '/integration_test/source_plugins_device_test.dart',
    'Synthetic benchmark',
    'WOWGALLERY_LIBRARY_CAPACITY',
    'Buffer probe requires the isolated Android benchmark',
  ];
  final testAsset = RegExp(
    r'(^|/)(test|test_driver|integration_test|benchmark|fixtures)(/|$)',
  );
  for (final file in archive.files.where((file) => file.isFile)) {
    if (file.name.startsWith('assets/flutter_assets/') &&
        testAsset.hasMatch(file.name)) {
      issues.add('Unexpected test asset: ${file.name}');
    }
    final sdkDebugValidation =
        mode == ApkMode.debug &&
        file.name.endsWith('/libVkLayer_khronos_validation.so');
    if (!sdkDebugValidation &&
        (file.name.contains('/libVkLayer_') ||
            file.name.endsWith('/libgapii.so'))) {
      issues.add('Unexpected tracing library: ${file.name}');
    }
    if (file.name == kernel || aot.contains(file.name)) {
      final text = latin1.decode(file.content);
      for (final marker in markers) {
        if (text.contains(marker))
          issues.add('Unexpected diagnostic code in ${file.name}: $marker');
      }
    }
    if (mode == ApkMode.release &&
        RegExp(r'^classes\d*\.dex$').hasMatch(file.name) &&
        latin1
            .decode(file.content)
            .contains('plugins.flutter.io/integration_test')) {
      issues.add('Unexpected integration_test channel in ${file.name}');
    }
  }
  for (final name in definedClasses) {
    if (name.startsWith('io.wowgallery.wowgallery.qa.ReleaseQa')) {
      issues.add('Unexpected isolated Release QA class: $name');
    }
    if (name.endsWith('.SourceTextValidationTest') ||
        name.endsWith('.LoginCookieOriginTest')) {
      issues.add('Unexpected project test class: $name');
    }
    if (mode == ApkMode.release &&
        (name.contains('.integration_test.') ||
            name.startsWith('org.junit.') ||
            name.startsWith('androidx.test.'))) {
      issues.add('Unexpected release test support: $name');
    }
  }
  return issues;
}

String analyzerExecutable(String? explicit) {
  if (explicit != null) return explicit;
  final sdk =
      Platform.environment['ANDROID_SDK_ROOT'] ??
      Platform.environment['ANDROID_HOME'] ??
      (Platform.isWindows && Platform.environment['LOCALAPPDATA'] != null
          ? '${Platform.environment['LOCALAPPDATA']}/Android/sdk'
          : null);
  if (sdk != null) {
    final candidate =
        '$sdk/cmdline-tools/latest/bin/apkanalyzer${Platform.isWindows ? '.bat' : ''}';
    if (File(candidate).existsSync()) return candidate;
  }
  return Platform.isWindows ? 'apkanalyzer.bat' : 'apkanalyzer';
}

Future<void> main(List<String> args) async {
  try {
    final options = <String, String>{};
    for (var i = 0; i < args.length; i += 2) {
      if (i + 1 >= args.length ||
          !['--mode', '--apk', '--output', '--apkanalyzer'].contains(args[i]) ||
          options.containsKey(args[i]))
        throw const FormatException('Invalid or duplicate option');
      options[args[i]] = args[i + 1];
    }
    final mode = switch (options['--mode']) {
      'debug' => ApkMode.debug,
      'release' => ApkMode.release,
      _ => throw const FormatException('--mode must be debug or release'),
    };
    final apk = File(options['--apk'] ?? '');
    if (!apk.existsSync()) throw const FormatException('APK does not exist');
    final analyzer = analyzerExecutable(options['--apkanalyzer']);
    Future<String> analyze(List<String> command) async {
      final process = await Process.run(
        analyzer,
        [...command, apk.absolute.path],
        runInShell:
            Platform.isWindows && analyzer.toLowerCase().endsWith('.bat'),
      );
      if (process.exitCode != 0)
        throw StateError(
          'apkanalyzer ${command.join(' ')} failed (${process.exitCode}): ${process.stderr}',
        );
      return '${process.stdout}'.trim();
    }

    // Reuse the Android SDK parser for the binary manifest and DEX class table.
    final id = await analyze(['manifest', 'application-id']);
    final manifest = await analyze(['manifest', 'print']);
    final flag = await analyze(['manifest', 'debuggable']);
    if (!['true', 'false'].contains(flag))
      throw const FormatException('Invalid debuggable result');
    final dex = await analyze(['dex', 'packages', '--defined-only']);
    final classes = <String>{};
    for (final line in const LineSplitter().convert(dex)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length == 6 && fields[0] == 'C' && fields[1] == 'd')
        classes.add(fields.last);
    }
    if (!dex.contains('<TOTAL>') || classes.isEmpty)
      throw const FormatException('Incomplete DEX definition report');
    final bytes = await apk.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    final issues = apkIsolationViolations(
      archive,
      mode: mode,
      applicationId: id,
      debuggable: flag == 'true',
      definedClasses: classes,
      manifest: manifest,
    );
    issues.addAll(smbNoticeViolations(archive));
    await verifyLibraryPackages(archive);
    final report = {
      'schema': 1,
      'mode': mode.name,
      'apkSha256': sha256.convert(bytes).toString(),
      'applicationId': id,
      'debuggable': flag == 'true',
      'definedClassCount': classes.length,
      'expectedSmbNotices': smbNotices,
      'sdkTestSupportClassCount': classes
          .where((name) => name.contains('.integration_test.'))
          .length,
      'debugSdkTestSupportAllowed': mode == ApkMode.debug,
      'instrumentationAbsent': !RegExp(r'<instrumentation\b')
          .hasMatch(manifest),
      'checkedAppPayloads': archive.files
          .where(
            (file) =>
                file.name.endsWith('/libapp.so') ||
                file.name == 'assets/flutter_assets/kernel_blob.bin',
          )
          .map((file) => file.name)
          .toList(),
      'issues': issues,
      'passed': issues.isEmpty,
    };
    final output = options['--output'];
    if (output != null) {
      final file = File(output);
      if (await file.exists() &&
          await FileSystemEntity.identical(file.path, apk.path))
        throw const FormatException('Report must not overwrite APK');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(report)}\n',
      );
    }
    stdout.writeln(
      jsonEncode({
        ...report,
        'issues': issues.take(12).toList(),
        'issueCount': issues.length,
      }),
    );
    if (issues.isNotEmpty) exitCode = 1;
  } catch (error) {
    stderr.writeln('APK isolation check failed: $error');
    exitCode = 2;
  }
}
