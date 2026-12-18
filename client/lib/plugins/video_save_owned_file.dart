import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as path;

class VideoSaveOwnedFileException implements Exception {
  const VideoSaveOwnedFileException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveOwnedFileException($code)';
}

/// Fingerprints an already settled host-owned file. The caller must retain its
/// workspace lease and prevent writers; this type cannot lock out other code.
/// It grants neither source access nor complete saving/publication.
class VideoSaveOwnedFile {
  VideoSaveOwnedFile._(
    this._root,
    this._file,
    this._stat,
    this.sha256,
    this._checkCurrent,
  );
  final Directory _root;
  final File _file;
  final FileStat _stat;
  final String sha256;
  final void Function() _checkCurrent;
  int get length => _stat.size;
  String get filePath => _file.path;

  static Future<VideoSaveOwnedFile> seal({
    required Directory staging,
    required File file,
    required int maxBytes,
    required void Function() checkCurrent,
  }) async {
    checkCurrent();
    if (maxBytes < 1 || maxBytes > 9007199254740991) {
      throw const VideoSaveOwnedFileException('limit');
    }
    try {
      final root = Directory(path.normalize(path.absolute(staging.path)));
      final target = File(path.normalize(path.absolute(file.path)));
      await _validate(root, target, checkCurrent);
      final before = await target.stat();
      checkCurrent();
      if (before.size < 1 || before.size > maxBytes) {
        throw const VideoSaveOwnedFileException('limit');
      }
      final digest = await _hash(target, before.size, checkCurrent);
      await _validate(root, target, checkCurrent);
      final after = await target.stat();
      checkCurrent();
      if (!_same(before, after)) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      return VideoSaveOwnedFile._(root, target, after, digest, checkCurrent);
    } on FileSystemException {
      checkCurrent();
      throw const VideoSaveOwnedFileException('unavailable');
    }
  }

  static bool _same(FileStat first, FileStat second) =>
      first.type == second.type &&
      first.size == second.size &&
      first.modified == second.modified;

  static Future<void> _validate(
    Directory root,
    File target,
    void Function() checkCurrent,
  ) async {
    checkCurrent();
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        await root.resolveSymbolicLinks() != root.path ||
        await FileSystemEntity.type(target.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await target.resolveSymbolicLinks() != target.path ||
        !path.isWithin(root.path, target.path)) {
      throw const VideoSaveOwnedFileException('invalid_input');
    }
    checkCurrent();
  }

  static Future<String> _hash(
    File file,
    int expected,
    void Function() checkCurrent, {
    int start = 0,
    int? end,
  }) async {
    var read = 0;
    final stream = file.openRead(start, end).map((bytes) {
      checkCurrent();
      if (bytes.isEmpty ||
          bytes.length > 64 * 1024 ||
          bytes.length > expected - read) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      read += bytes.length;
      return bytes;
    });
    final digest = await crypto.sha256.bind(stream).single;
    checkCurrent();
    if (read != expected) {
      throw const VideoSaveOwnedFileException('object_changed');
    }
    return digest.toString();
  }

  /// Binds a bounded sample's actual stored bytes to a native packet hash.
  /// This is not a new whole-file seal: the caller must still verify the full
  /// object before/after its complete sample walk and retain writer exclusion.
  Future<String> payloadSha256(int offset, int size) async {
    _checkCurrent();
    if (offset < 0 || size < 1 || offset > length || size > length - offset) {
      throw const VideoSaveOwnedFileException('payload_bounds');
    }
    try {
      await _validate(_root, _file, _checkCurrent);
      if (!_same(_stat, await _file.stat())) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      _checkCurrent();
      final digest = await _hash(
        _file,
        size,
        _checkCurrent,
        start: offset,
        end: offset + size,
      );
      await _validate(_root, _file, _checkCurrent);
      if (!_same(_stat, await _file.stat())) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      _checkCurrent();
      return digest;
    } on FileSystemException {
      _checkCurrent();
      throw const VideoSaveOwnedFileException('unavailable');
    }
  }

  Future<void> verify() async {
    try {
      await _validate(_root, _file, _checkCurrent);
      if (!_same(_stat, await _file.stat())) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      _checkCurrent();
      if (await _hash(_file, length, _checkCurrent) != sha256) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      await _validate(_root, _file, _checkCurrent);
      if (!_same(_stat, await _file.stat())) {
        throw const VideoSaveOwnedFileException('object_changed');
      }
      _checkCurrent();
    } on FileSystemException {
      _checkCurrent();
      throw const VideoSaveOwnedFileException('unavailable');
    }
  }
}
