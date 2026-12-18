import 'dart:io';
import 'dart:isolate';
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart';

enum CacheCategory { browsing, sharing }

class CacheUsage {
  const CacheUsage(this.bytes, this.files, {this.unreadable = 0});
  final int? bytes;
  final int files, unreadable;
}

class CacheClearResult {
  const CacheClearResult(
    this.deletedBytes,
    this.deletedFiles,
    this.skipped,
    this.failures,
  );
  final int deletedBytes, deletedFiles, skipped;

  /// Paths stay within the host; UI displays counts, never filesystem details.
  final Map<String, Object> failures;
}

class CacheLease {
  CacheLease(this._release);
  void Function()? _release;
  void release() {
    final action = _release;
    _release = null;
    action?.call();
  }
}

class CacheFileInUse implements Exception {
  const CacheFileInUse();
}

class CacheClearPreview {
  CacheClearPreview._(
    this._owner,
    this._categories,
    this._files,
    this.instanceId,
    this.skipped,
  );
  final HostCacheManager _owner;
  final Set<CacheCategory> _categories;
  final Map<String, ({int bytes, DateTime modified})> _files;
  final String? instanceId;
  final int skipped;
  int get files => _files.length;
  int get bytes => _files.values.fold(0, (n, f) => n + f.bytes);
}

/// Only positively identified host files are eligible. No source script receives
/// this module or its filesystem paths. Leases cover both writes and reads.
class HostCacheManager {
  HostCacheManager(this.temporary, {Future<void> Function(File)? deleteFile})
    : _delete =
          deleteFile ??
          ((file) async {
            await file.delete();
          });
  final Directory temporary;
  final Future<void> Function(File) _delete;
  final _registered = <String, CacheCategory>{};
  final _leases = <String, int>{};
  final _deleting = <String>{};
  final _ownership = <String, String>{};
  Future<void>? _ownerLoad;
  Future<void> _ownerWrites = Future.value();
  bool _ownerDirty = false, _ownerWriting = false;
  bool ownershipReadable = true;
  File get _ownerFile =>
      File(p.join(temporary.path, '.wowgallery-cache-owners.json'));
  Future<void> _loadOwners() => _ownerLoad ??= (() async {
    try {
      if (!await _ownerFile.exists()) return;
      final raw = jsonDecode(await _ownerFile.readAsString());
      if (raw is! Map || raw['version'] != 1 || raw['files'] is! Map) {
        throw const FormatException('Invalid cache attribution');
      }
      for (final entry in (raw['files'] as Map).entries) {
        if (entry.key is! String || entry.value is! String) continue;
        final key = _key(p.join(temporary.path, entry.key));
        if (_inside(key) &&
            RegExp(r'^[a-zA-Z0-9_.-]{1,100}$').hasMatch(entry.value)) {
          _ownership.putIfAbsent(key, () => entry.value as String);
        }
      }
    } catch (_) {
      ownershipReadable = false;
    }
  })();
  // Keep the v1 relative-path format. Pass just the directory and owners
  // to a worker, never the manager, its file leases or deletion callbacks.
  static String _encodeOwners(String root, Map<String, String> owners) {
    final base = p.normalize(p.absolute(root));
    final directory = base.endsWith(p.separator) ? base : '$base${p.separator}';
    return jsonEncode({
      'version': 1,
      'files': {
        for (final entry in owners.entries)
          (entry.key.startsWith(directory)
                  ? entry.key.substring(directory.length)
                  : p.relative(entry.key, from: root)):
              entry.value,
      },
    });
  }

  static Future<String> _encodeLargeIndex(
    String root,
    Map<String, String> owners,
  ) => Isolate.run(() => _encodeOwners(root, owners));

  void _saveOwners() {
    _ownerDirty = true;
    if (_ownerWriting) return;
    _ownerWriting = true;
    _ownerWrites =
        (() async {
              await _loadOwners();
              while (_ownerDirty) {
                _ownerDirty = false;
                if (!await temporary.exists()) return;
                final staging = File('${_ownerFile.path}.tmp');
                // Isolate.run copies the map at dispatch. Changes during encoding
                // set _ownerDirty and are included before this writer settles.
                final encoded = _ownership.length < 128
                    ? _encodeOwners(temporary.path, _ownership)
                    : await _encodeLargeIndex(temporary.path, _ownership);
                await staging.writeAsString(encoded, flush: true);
                await staging.rename(_ownerFile.path);
              }
            })()
            .catchError((Object _) {
              ownershipReadable = false;
            })
            .whenComplete(() {
              _ownerWriting = false;
            });
  }

  Future<void> flushOwnership() => _ownerWrites;

  /// Called only after the host abandons or removes its own temporary file.
  Future<void> forget(File file) async {
    await _loadOwners();
    final key = _key(file.path);
    _registered.remove(key);
    if (_ownership.remove(key) != null) _saveOwners();
  }

  Future<void> pruneAttribution({void Function()? check}) async {
    check?.call();
    await _loadOwners();
    var changed = false;
    for (final key in _ownership.keys.toList()) {
      check?.call();
      if ((_leases[key] ?? 0) > 0 || _deleting.contains(key)) continue;
      try {
        if (await FileSystemEntity.type(key, followLinks: false) ==
            FileSystemEntityType.notFound) {
          _ownership.remove(key);
          _registered.remove(key);
          changed = true;
        }
      } on FileSystemException {
        ownershipReadable = false;
      }
    }
    if (changed) _saveOwners();
  }

  int _sharingSessions = 0;
  CacheLease retainSharingSession() {
    _sharingSessions++;
    return CacheLease(() => _sharingSessions--);
  }

  final onDeleted = <void Function(String)>[];
  Future<CacheClearResult>? _clearing;
  String _key(String path) => p.normalize(p.absolute(path));
  bool _inside(String path) => p.isWithin(_key(temporary.path), _key(path));
  void register(File file, CacheCategory category, {String? instanceId}) {
    if (!_inside(file.path)) {
      throw ArgumentError('File is outside the host cache');
    }
    _registered[_key(file.path)] = category;
    if (instanceId != null) {
      if (!RegExp(r'^[a-zA-Z0-9_.-]{1,100}$').hasMatch(instanceId)) {
        throw ArgumentError.value(instanceId);
      }
      final path = _key(file.path);
      if (_ownership[path] == instanceId) return;
      _ownership[path] = instanceId;
      _saveOwners();
    }
  }

  Future<Map<String?, Map<CacheCategory, CacheUsage>>> inspectByInstance({
    void Function()? check,
  }) async {
    check?.call();
    await pruneAttribution(check: check);
    await flushOwnership();
    await _loadOwners();
    final totals =
        <String?, Map<CacheCategory, ({int bytes, int files, int errors})>>{};
    await for (final file in _files()) {
      check?.call();
      final category = _category(file);
      if (category == null) continue;
      final scope = totals[_ownership[_key(file.path)]] ??= {};
      final old = scope[category] ?? (bytes: 0, files: 0, errors: 0);
      try {
        scope[category] = (
          bytes: old.bytes + await file.length(),
          files: old.files + 1,
          errors: old.errors,
        );
      } catch (_) {
        scope[category] = (
          bytes: old.bytes,
          files: old.files + 1,
          errors: old.errors + 1,
        );
      }
    }
    return {
      for (final scope in totals.entries)
        scope.key: {
          for (final row in scope.value.entries)
            row.key: CacheUsage(
              row.value.errors == 0 ? row.value.bytes : null,
              row.value.files,
              unreadable: row.value.errors,
            ),
        },
    };
  }

  Future<CacheClearPreview> previewClear(
    Set<CacheCategory> categories, {
    String? instanceId,
    int? retainBytes,
  }) async {
    if (retainBytes != null && retainBytes < 0) {
      throw ArgumentError.value(retainBytes);
    }
    await flushOwnership();
    await _loadOwners();
    final candidates = <String, ({int bytes, DateTime modified})>{};
    var skipped = 0, total = 0;
    await for (final file in _files()) {
      final key = _key(file.path), category = _category(file);
      if (!categories.contains(category) ||
          instanceId != null && _ownership[key] != instanceId) {
        continue;
      }
      if (await FileSystemEntity.type(key, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      FileStat stat;
      try {
        stat = await file.stat();
      } on FileSystemException {
        skipped++;
        continue;
      }
      if (stat.type != FileSystemEntityType.file) {
        skipped++;
        continue;
      }
      total += stat.size;
      if ((_leases[key] ?? 0) > 0 ||
          _sharingSessions > 0 && category == CacheCategory.sharing) {
        skipped++;
        continue;
      }
      candidates[key] = (bytes: stat.size, modified: stat.modified);
    }
    final selected = <String, ({int bytes, DateTime modified})>{};
    final order = candidates.keys.toList()
      ..sort(
        (a, b) => candidates[a]!.modified.compareTo(candidates[b]!.modified),
      );
    for (final key in order) {
      if (retainBytes != null && total <= retainBytes) break;
      selected[key] = candidates[key]!;
      total -= candidates[key]!.bytes;
    }
    return CacheClearPreview._(
      this,
      Set.unmodifiable(categories),
      Map.unmodifiable(selected),
      instanceId,
      skipped,
    );
  }

  Future<CacheClearResult> applyPreview(CacheClearPreview preview) {
    if (!identical(preview._owner, this)) {
      throw ArgumentError('Preview belongs to another cache');
    }
    if (_clearing != null) throw StateError('A cache clear is already running');
    return _clearing = _clear(
      preview._categories,
      preview: preview,
    ).whenComplete(() => _clearing = null);
  }

  CacheLease retain(File file) {
    final key = _key(file.path);
    if (_deleting.contains(key)) {
      throw const FileSystemException('Cache file is being cleared');
    }
    _leases.update(key, (n) => n + 1, ifAbsent: () => 1);
    return CacheLease(() {
      final count = _leases[key] ?? 0;
      if (count <= 1) {
        _leases.remove(key);
      } else {
        _leases[key] = count - 1;
      }
    });
  }

  CacheCategory? _category(File file) {
    final key = _key(file.path);
    if (!_inside(key)) return null;
    final parent = p.dirname(key);
    final name = p.basename(key);
    if (parent == _key(p.join(temporary.path, 'asset-fingerprints')) &&
        RegExp(r'^features\.sqlite3(?:-journal|-wal|-shm)?$').hasMatch(name)) {
      return CacheCategory.browsing;
    }
    if (parent == _key(temporary.path) &&
        RegExp(
          r'^wowgallery-work-[a-f0-9]{32}\.(?:image|jpg|png|gif|webp|bmp|heic|heif|avif|bin)$',
        ).hasMatch(name)) {
      return CacheCategory.sharing;
    }
    if (parent == _key(temporary.path) ||
        parent == _key(p.join(temporary.path, 'share_plus'))) {
      if (parent != _key(temporary.path) &&
          RegExp(
            r'^source-(?:\d+|media-[a-zA-Z0-9]+-\d+|document-[a-zA-Z0-9-]+\.image)(?:\.[a-zA-Z0-9]+)?$',
          ).hasMatch(name)) {
        return CacheCategory.sharing;
      }
      if (RegExp(
        r'^source-(?:\d+|media-[a-zA-Z0-9]+-\d+|document-[a-zA-Z0-9-]+\.image)$',
      ).hasMatch(name)) {
        return CacheCategory.browsing;
      }
      if (RegExp(
        r'^(?:source-(?:\d+|media-[a-zA-Z0-9]+-\d+)\.gif|wowgallery-export-[a-zA-Z0-9-]+\.(?:gif|zip|json|png|jpg))$',
      ).hasMatch(name)) {
        return CacheCategory.sharing;
      }
    }
    if (parent == _key(p.join(temporary.path, 'clipboard')) &&
        RegExp(
          r'^[a-fA-F0-9-]{36}\.(jpg|png|gif|webp|bmp|heic|avif)$',
        ).hasMatch(name)) {
      return CacheCategory.sharing;
    }
    return _registered[key];
  }

  Stream<File> _files() async* {
    if (!await temporary.exists()) return;
    await for (final entity in temporary.list(followLinks: false)) {
      if (entity is File) {
        yield entity;
      } else if (entity is Directory &&
          {
            'clipboard',
            'share_plus',
            'asset-fingerprints',
          }.contains(p.basename(entity.path)) &&
          await FileSystemEntity.type(entity.path, followLinks: false) ==
              FileSystemEntityType.directory) {
        await for (final child in entity.list(followLinks: false)) {
          if (child is File) yield child;
        }
      }
    }
  }

  Future<Map<CacheCategory, CacheUsage>> inspect() async {
    final sizes = <CacheCategory, int>{
      for (final c in CacheCategory.values) c: 0,
    };
    final counts = <CacheCategory, int>{
      for (final c in CacheCategory.values) c: 0,
    };
    final errors = <CacheCategory, int>{
      for (final c in CacheCategory.values) c: 0,
    };
    try {
      await for (final file in _files()) {
        final c = _category(file);
        if (c == null) continue;
        try {
          final stat = await file.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          sizes[c] = sizes[c]! + stat.size;
          counts[c] = counts[c]! + 1;
        } catch (_) {
          errors[c] = errors[c]! + 1;
        }
      }
    } on FileSystemException {
      for (final c in CacheCategory.values) {
        errors[c] = errors[c]! + 1;
      }
    }
    return {
      for (final c in CacheCategory.values)
        c: CacheUsage(
          errors[c] == 0 ? sizes[c] : null,
          counts[c]!,
          unreadable: errors[c]!,
        ),
    };
  }

  Future<CacheClearResult> clear(Set<CacheCategory> categories) {
    // Repeated taps cannot race two delete passes over the same file.
    return _clearing ??= _clear(
      categories,
    ).whenComplete(() => _clearing = null);
  }

  Future<CacheClearResult> _clear(
    Set<CacheCategory> categories, {
    CacheClearPreview? preview,
  }) async {
    var bytes = 0, files = 0, skipped = preview?.skipped ?? 0;
    final failures = <String, Object>{};
    try {
      await for (final file in _files()) {
        final key = _key(file.path);
        if (!categories.contains(_category(file))) continue;
        if (preview != null &&
            (!preview._files.containsKey(key) ||
                preview.instanceId != null &&
                    _ownership[key] != preview.instanceId)) {
          continue;
        }
        if ((_leases[key] ?? 0) > 0 ||
            _sharingSessions > 0 && _category(file) == CacheCategory.sharing) {
          skipped++;
          continue;
        }
        _deleting.add(key);
        try {
          final stat = await FileSystemEntity.type(key, followLinks: false);
          if (stat != FileSystemEntityType.file) continue;
          final size = await file.length();
          if (preview != null) {
            final expected = preview._files[key]!;
            if (size != expected.bytes ||
                (await file.stat()).modified != expected.modified) {
              skipped++;
              continue;
            }
          }
          await _delete(file);
          files++;
          bytes += size;
          _registered.remove(key);
          _ownership.remove(key);
          for (final callback in List.of(onDeleted)) {
            callback(file.path);
          }
        } on CacheFileInUse {
          skipped++;
        } catch (error) {
          failures[key] = error;
        } finally {
          _deleting.remove(key);
        }
      }
    } on FileSystemException catch (error) {
      failures[temporary.path] = error;
    }
    if (files > 0) {
      _saveOwners();
      await flushOwnership();
    }
    return CacheClearResult(bytes, files, skipped, Map.unmodifiable(failures));
  }
}

Future<HostCacheManager>? _hostCache;
Future<HostCacheManager> get hostCacheManager =>
    _hostCache ??= getTemporaryDirectory().then(
      (root) => HostCacheManager(
        root,
        deleteFile: (file) async {
          if (Platform.isAndroid &&
              p.dirname(file.path) == p.join(root.path, 'clipboard')) {
            final deleted = await const MethodChannel(
              'io.wowgallery.wowgallery/source_platform',
            ).invokeMethod<bool>('clearClipboardFile', {'path': file.path});
            if (deleted != true) throw const CacheFileInUse();
          } else {
            await file.delete();
          }
        },
      ),
    );

/// Protected support data is counted separately and is never passed to clear.
Future<CacheUsage> directoryUsage(
  Directory directory, {
  void Function()? check,
}) async {
  check?.call();
  var bytes = 0, files = 0, errors = 0;
  try {
    if (!await directory.exists()) return const CacheUsage(0, 0);
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      check?.call();
      if (entity is! File) continue;
      try {
        bytes += await entity.length();
        files++;
      } on FileSystemException {
        errors++;
      }
    }
  } on FileSystemException {
    errors++;
  }
  return CacheUsage(errors == 0 ? bytes : null, files, unreadable: errors);
}
