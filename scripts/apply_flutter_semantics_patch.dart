import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

Future<String> digest(File file) async =>
    sha256.convert(await file.readAsBytes()).toString();

Future<String> sourceDigest(File file) async => sha256
    .convert(utf8.encode((await file.readAsString()).replaceAll('\r\n', '\n')))
    .toString();

Future<void> main(List<String> args) async {
  if (args.length != 4 ||
      args[0] != '--shared-flutter-root' ||
      args[2] != '--flutter-root') {
    throw ArgumentError('Explicit shared and isolated Flutter roots required');
  }
  final shared = await Directory(args[1]).resolveSymbolicLinks();
  final isolated = await Directory(args[3]).resolveSymbolicLinks();
  if (p.equals(shared, isolated) || p.isWithin(shared, isolated)) {
    throw StateError('Use a separate SDK checkout; shared SDK is read-only');
  }
  final cache = await Directory('$isolated/bin/cache').resolveSymbolicLinks();
  if (!p.isWithin(isolated, cache)) {
    throw StateError('The isolated SDK must have its own artifact cache');
  }
  final patches = File.fromUri(Platform.script).parent;
  final manifest = jsonDecode(
    await File('${patches.path}/flutter_patches/192724.json').readAsString(),
  ) as Map;
  final patch = File(
    '${patches.path}/flutter_patches/192724-semantics-geometry.patch',
  );
  if (await digest(patch) != manifest['patchSha256']) {
    throw StateError('Pinned backport bytes changed');
  }
  final version = jsonDecode(
    await File('$cache/flutter.version.json').readAsString(),
  ) as Map;
  if (version['frameworkVersion'] != manifest['flutterVersion'] ||
      version['frameworkRevision'] != manifest['frameworkRevision']) {
    throw StateError('Backport applies only to the recorded Flutter 3.47.7');
  }
  Future<String> git(List<String> arguments) async {
    final result = await Process.run('git', ['-C', isolated, ...arguments]);
    if (result.exitCode != 0) {
      throw StateError('SDK inspection or patch failed: ${result.stderr}');
    }
    return '${result.stdout}'.trim();
  }

  if (await git(['rev-parse', 'HEAD']) != manifest['frameworkRevision']) {
    throw StateError('SDK checkout revision differs from the backport base');
  }
  final path = manifest['path'] as String;
  final modified = (await git(['diff', '--name-only', 'HEAD']))
      .split('\n')
      .where((name) => name.isNotEmpty);
  if (modified.any((name) => name != path) ||
      (await git([
        'ls-files',
        '--others',
        '--exclude-standard',
        '--',
        'packages/flutter/lib',
      ])).isNotEmpty) {
    throw StateError(
      'Unrelated framework modifications must be reviewed first',
    );
  }
  final original = File('$shared/$path');
  final target = File('$isolated/$path');
  if (!p.isWithin(shared, await original.resolveSymbolicLinks()) ||
      !p.isWithin(isolated, await target.resolveSymbolicLinks())) {
    throw StateError('Framework source must remain inside its own SDK');
  }
  final sharedRawBefore = await digest(original);
  if (await sourceDigest(original) != manifest['originalSha256']) {
    throw StateError('Shared baseline differs from the recorded source');
  }
  final before = await sourceDigest(target);
  if (before == manifest['originalSha256']) {
    await git(['apply', '--check', patch.path]);
    await git(['apply', patch.path]);
  } else if (before != manifest['patchedSha256']) {
    throw StateError('Unknown target framework bytes; nothing was patched');
  }
  if (await sourceDigest(target) != manifest['patchedSha256'] ||
      await digest(original) != sharedRawBefore) {
    throw StateError('SDK source integrity verification failed');
  }
  final receipt = {
    ...manifest,
    'sharedFlutterRoot': shared,
    'flutterRoot': isolated,
    'sharedSourceUnchanged': true,
    'sharedOriginalRawSha256': sharedRawBefore,
    'flutterSemanticsSourceSha256': await digest(target),
  };
  await File('$isolated/wowgallery-semantics-backport.json')
      .writeAsString('${jsonEncode(receipt)}\n');
  stdout.writeln(jsonEncode(receipt));
}
