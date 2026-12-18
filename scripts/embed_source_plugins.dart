import 'dart:convert';
import 'dart:io';

import 'plugin_release_lock.dart';

/// Copies public signed distributions into Flutter's asset boundary.
Future<void> main() async {
  // Production never embeds the development archive, even when the new
  // distribution is missing. Standalone fixtures have no application pubspec.
  final baseOnly = File('client/pubspec.yaml').existsSync();
  final source = Directory(baseOnly ? 'plugins/bundled' : 'plugins/repository');
  if (baseOnly) {
    await verifyBundledRelease(source);
  } else {
    await verifyReleaseLock(Directory('plugins'));
  }
  final target = Directory('client/assets/source_plugins');
  target.createSync(recursive: true);
  Directory('${target.path}/packages').createSync(recursive: true);
  final envelope =
      jsonDecode(File('${source.path}/index.json').readAsStringSync()) as Map;
  final index = jsonDecode(envelope['payload'] as String) as Map;
  final rollback = File(
    baseOnly
        ? 'plugins/bundled/rollback.json'
        : 'plugins/bundled_rollback.json',
  );
  void checkIds(Map index) {
    final ids = (index['plugins'] as List).map((p) => p['id']).toSet();
    if (baseOnly &&
        (index['publisher'] != 'wowgallery.base' ||
            ids.length != 3 ||
            (index['plugins'] as List).length != 3 ||
            !ids.containsAll(['device', 'smb', 'webdav']))) {
      throw const FormatException(
        'Expected only the three signed library plugins',
      );
    }
  }

  checkIds(index);
  final rollbackIndex = rollback.existsSync()
      ? (jsonDecode(rollback.readAsStringSync()) as Map)['index'] as String?
      : null;
  final retained = rollback.existsSync()
      ? (jsonDecode(rollback.readAsStringSync()) as Map)['packages'] as List
      : const [];
  if (baseOnly &&
      (rollbackIndex != 'rollback-index.json' || retained.isNotEmpty)) {
    throw const FormatException(
      'Distribution requires a signed base-only rollback index',
    );
  }
  final paths = <String>{
    for (final item in index['plugins']) item['url'] as String,
    ...retained.cast<String>(),
  };
  if (rollbackIndex != null) {
    if (!RegExp(r'^[a-zA-Z0-9_.-]+\.json$').hasMatch(rollbackIndex)) {
      throw const FormatException('Invalid rollback index filename');
    }
    final oldEnvelope = jsonDecode(
      File('${source.path}/$rollbackIndex').readAsStringSync(),
    ) as Map;
    final oldIndex = jsonDecode(oldEnvelope['payload'] as String) as Map;
    checkIds(oldIndex);
    paths.addAll([
      for (final item in oldIndex['plugins']) item['url'] as String,
    ]);
    File('${source.path}/$rollbackIndex')
        .copySync('${target.path}/rollback-index.json');
  }
  for (final path in paths) {
    if (!RegExp(r'^packages/[a-zA-Z0-9_.-]+\.wgp$').hasMatch(path))
      throw const FormatException('Invalid package filename');
    if (!File('${source.path}/$path').existsSync())
      throw FormatException('Missing source package: $path');
  }
  final keep = {for (final path in paths) path.split('/').last};
  for (final path in paths) {
    File('${source.path}/$path').copySync('${target.path}/$path');
  }
  // Remove only stale generated package copies in this verified asset directory.
  final packageRoot = Directory('${target.absolute.path}/packages');
  for (final file
      in packageRoot.listSync(followLinks: false).whereType<File>()) {
    if (file.path.endsWith('.wgp') &&
        !keep.contains(file.uri.pathSegments.last))
      file.deleteSync();
  }
  File('${source.path}/index.json').copySync('${target.path}/index.json');
  stdout.writeln(
    'Embedded ${index['plugins'].length} current packages and ${retained.length} retained package copies.',
  );
}
