import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:source_plugin_sdk/source_plugin_sdk.dart';

import 'plugin_messages.dart' show requirePlainPath;

/// Derive a review proposal only from signed distribution bytes. Never updates
/// the reviewed lock, generated entries, or trust settings.
Future<Map<String, dynamic>> releaseInventory(
  Directory root, {
  Directory? distribution,
  bool bundled = false,
  bool rollback = false,
}) async {
  if (rollback && !bundled)
    throw ArgumentError('Only base packages have a rollback index');
  final path = root.path;
  final repo = distribution?.path ?? '$path/repository';
  requirePlainPath(repo, FileSystemEntityType.directory);
  requirePlainPath('$repo/packages', FileSystemEntityType.directory);
  List<int> bytes(String file) {
    requirePlainPath(file, FileSystemEntityType.file);
    return File(file).readAsBytesSync();
  }

  final catalog = bundled
      ? const ['device', 'webdav', 'smb']
      : jsonDecode(utf8.decode(bytes('$path/catalog.json'))) as List;
  final file = rollback ? 'rollback-index.json' : 'index.json';
  final envelope = jsonDecode(utf8.decode(bytes('$repo/$file'))) as Map;
  final public = base64Decode(envelope['publicKey'] as String);
  final key = SimplePublicKey(public, type: KeyPairType.ed25519);
  final signer = Ed25519();
  Future<void> verify(List<int> data, dynamic signature) async {
    if (!await signer.verify(
      data,
      signature: Signature(base64Decode(signature as String), publicKey: key),
    )) {
      throw const FormatException('Invalid distribution signature');
    }
  }

  final payload = envelope['payload'] as String;
  await verify(utf8.encode(payload), envelope['signature']);
  final index = jsonDecode(payload) as Map;
  final items = index['plugins'] as List;
  if (bundled &&
      (index['publisher'] != 'wowgallery.base' ||
          sha256.convert(public).toString() !=
              '4ec3e8ef3975e0e1f14c54a9a5bcfd8e323f70d839d67202255561e2f4053e75')) {
    throw const FormatException('Unexpected base publisher');
  }
  if (index['schemaVersion'] != 1 ||
      catalog.isEmpty ||
      catalog.toSet().length != catalog.length ||
      jsonEncode(catalog) !=
          jsonEncode([for (final item in items) item['id']])) {
    throw const FormatException('Catalog and signed package order differ');
  }
  final inventory = <String, Object>{};
  for (final entry in items) {
    final id = entry['id'] as String;
    final url = entry['url'] as String;
    if (!RegExp(r'^packages/[a-zA-Z0-9_.-]+\.wgp$').hasMatch(url)) {
      throw FormatException('Invalid package path for $id');
    }
    final data = bytes('$repo/$url');
    final digest = sha256.convert(data).toString();
    if (data.length > 4 * 1024 * 1024 || digest != entry['sha256'])
      throw FormatException('Package digest mismatch: $id');
    await verify(data, entry['signature']);
    final files = ZipDecoder().decodeBytes(data);
    if (files.length != 2 ||
        files.any((f) => !f.isFile || f.size > 2 * 1024 * 1024) ||
        files.findFile('manifest.json') == null ||
        files.findFile('main.dart') == null) {
      throw FormatException('Invalid archive for $id');
    }
    final raw = jsonMap(
      jsonDecode(utf8.decode(files.findFile('manifest.json')!.content)),
    );
    final manifest = PluginManifest.fromJson(raw);
    if (manifest.id != id ||
        manifest.publisher != index['publisher'] ||
        manifest.version != entry['version'] ||
        manifest.name != entry['name']) {
      throw FormatException('Signed package identity mismatch: $id');
    }
    inventory[id] = {
      'version': manifest.version,
      'sha256': digest,
      'sdkMajor': raw['sdkMajor'],
      'sdk': raw['sdk'],
      'role': manifest.role.name,
      'permissions': manifest.permissions.toList()..sort(),
      'domains': manifest.domains.toList()..sort(),
      'requiredHostCapabilities': manifest.requiredHostCapabilities.toList()
        ..sort(),
    };
  }
  return {
    'schema': 1,
    if (bundled || index.containsKey('generation'))
      'payloadSha256': sha256.convert(utf8.encode(payload)).toString(),
    if (index.containsKey('generation')) 'generation': index['generation'],
    'publisher': index['publisher'],
    'publicKeySha256': sha256.convert(public).toString(),
    'plugins': inventory,
  };
}

Future<Map<String, dynamic>> bundledInventory(Directory source) async => {
  for (final rollback in [false, true])
    rollback ? 'rollback' : 'current': await releaseInventory(
      source,
      distribution: source,
      bundled: true,
      rollback: rollback,
    ),
};

Future<void> verifyBundledRelease(Directory source) async {
  _compareLock(source, await bundledInventory(source));
}

Future<void> verifyReleaseLock(
  Directory root, {
  Directory? distribution,
}) async {
  _compareLock(root, await releaseInventory(root, distribution: distribution));
}

void _compareLock(Directory root, Map<String, dynamic> inventory) {
  final path = '${root.path}/release.lock.json';
  requirePlainPath(path, FileSystemEntityType.file);
  final locked = jsonDecode(File(path).readAsStringSync());
  if (jsonEncode(locked) != jsonEncode(inventory)) {
    throw const FormatException(
      'Distribution differs from reviewed release.lock.json',
    );
  }
}

Future<void> main(List<String> args) async {
  final options = [...args];
  final proposal = options.remove('--proposal');
  final base = options.remove('--bundled');
  final root = Directory(base ? 'plugins/bundled' : 'plugins');
  Directory? distribution;
  if (!base && options.length == 2 && options.first == '--distribution') {
    distribution = Directory(options.last);
  } else if (options.isNotEmpty) {
    throw ArgumentError(
      'Expected [--proposal] [--bundled | --distribution PATH]',
    );
  }
  final inventory = base
      ? await bundledInventory(root)
      : await releaseInventory(root, distribution: distribution);
  if (proposal) {
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(inventory));
  } else {
    _compareLock(root, inventory);
  }
}
