import 'dart:io';

import 'package:path/path.dart' as path;

import '../core/local_write_queue.dart';
import 'video_save_storage.dart';

/// Host-owned video staging only. Retained files count even when no job is
/// running. Reservations never authorize a source read or delete any files.
class VideoSaveStagingBudget {
  VideoSaveStagingBudget._(
    this._root,
    this._key,
    this.maxBytes,
    this.minFreeBytes,
  );
  static final _active = <String>{};
  static const _maxInteger = 9007199254740991;
  final Directory _root;
  final String _key;
  final int maxBytes, minFreeBytes;
  final _writes = LocalWriteQueue();
  final _reservations = <VideoSaveStagingReservation>{};
  bool _closed = false;

  /// The caller supplies the application's dedicated private video directory,
  /// never an imported or plugin-selected directory. Capacity is for app data.
  static Future<VideoSaveStagingBudget> open(
    Directory root, {
    required int maxBytes,
    required int minFreeBytes,
  }) async {
    if (maxBytes < 1 ||
        maxBytes > _maxInteger ||
        minFreeBytes < 0 ||
        minFreeBytes > _maxInteger) {
      throw const VideoSaveStorageException('limit');
    }
    try {
      if (await FileSystemEntity.type(root.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const VideoSaveStorageException('invalid_directory');
      }
      final resolved = Directory(await root.resolveSymbolicLinks());
      final key = Platform.isWindows
          ? resolved.path.toLowerCase()
          : resolved.path;
      if (!_active.add(key)) throw const VideoSaveStorageException('in_use');
      return VideoSaveStagingBudget._(resolved, key, maxBytes, minFreeBytes);
    } on FileSystemException {
      throw const VideoSaveStorageException('unavailable');
    }
  }

  void _check() {
    if (_closed) throw const VideoSaveStorageException('closed');
  }

  Future<int> _used(void Function() checkCurrent) async {
    try {
      if (await FileSystemEntity.type(_root.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          await _root.resolveSymbolicLinks() != _root.path) {
        throw const VideoSaveStorageException('invalid_directory');
      }
      var used = 0, entries = 0;
      final pending = <(Directory, int)>[(_root, 0)];
      while (pending.isNotEmpty) {
        checkCurrent();
        final (directory, depth) = pending.removeLast();
        if (depth > 8) throw const VideoSaveStorageException('limit');
        if (await FileSystemEntity.type(directory.path, followLinks: false) !=
                FileSystemEntityType.directory ||
            await directory.resolveSymbolicLinks() != directory.path) {
          throw const VideoSaveStorageException('invalid_directory');
        }
        checkCurrent();
        await for (final entry in directory.list(followLinks: false)) {
          checkCurrent();
          if (++entries > 65536) throw const VideoSaveStorageException('limit');
          final type = await FileSystemEntity.type(
            entry.path,
            followLinks: false,
          );
          checkCurrent();
          if (type == FileSystemEntityType.directory) {
            pending.add((Directory(entry.path), depth + 1));
          } else if (type == FileSystemEntityType.file) {
            final length = await File(entry.path).length();
            checkCurrent();
            if (length < 0 || length > maxBytes - used) {
              throw const VideoSaveStorageException('quota');
            }
            used += length;
          } else {
            throw const VideoSaveStorageException('invalid_directory');
          }
        }
      }
      checkCurrent();
      return used;
    } on FileSystemException {
      checkCurrent();
      throw const VideoSaveStorageException('unavailable');
    }
  }

  Future<int> _capacity(
    int additional,
    void Function() checkCurrent, {
    int? maximumBytes,
  }) async {
    _check();
    checkCurrent();
    final used = await _used(checkCurrent);
    checkCurrent();
    final reserved = _reservations.fold<int>(
      0,
      (sum, lease) => sum + lease._remaining,
    );
    final quotaRemaining = maxBytes - used - reserved;
    if (additional > quotaRemaining) {
      throw const VideoSaveStorageException('quota');
    }
    final storage = await VideoSaveStorage.query();
    checkCurrent();
    final freeRemaining = storage.availableBytes - reserved - minFreeBytes;
    if (additional > freeRemaining) {
      throw const VideoSaveStorageException('space');
    }
    var cap = maximumBytes ?? additional;
    if (cap > quotaRemaining) cap = quotaRemaining;
    if (cap > freeRemaining) cap = freeRemaining;
    return cap;
  }

  Future<void> _verifyStagingDirectory(
    Directory? stagingDirectory,
    void Function() checkCurrent,
  ) async {
    if (stagingDirectory == null) return;
    try {
      final type = await FileSystemEntity.type(
        stagingDirectory.path,
        followLinks: false,
      );
      checkCurrent();
      if (type != FileSystemEntityType.directory ||
          !path.isWithin(
            _root.path,
            await stagingDirectory.resolveSymbolicLinks(),
          )) {
        throw const VideoSaveStorageException('invalid_directory');
      }
      checkCurrent();
    } on FileSystemException {
      checkCurrent();
      throw const VideoSaveStorageException('unavailable');
    }
  }

  Future<VideoSaveStagingReservation> reserve(
    int bytes, {
    required void Function() checkCurrent,
    Directory? stagingDirectory,
  }) => _writes.run(() async {
    _check();
    checkCurrent();
    if (bytes < 1 || bytes > maxBytes) {
      throw const VideoSaveStorageException('limit');
    }
    await _verifyStagingDirectory(stagingDirectory, checkCurrent);
    await _capacity(bytes, checkCurrent);
    checkCurrent();
    final reservation = VideoSaveStagingReservation._(
      this,
      bytes,
      checkCurrent,
    );
    _reservations.add(reservation);
    return reservation;
  });

  /// Reserve the largest currently available cap up to [bytes]. The caller
  /// supplies its already-proven minimum payload/overhead; this does not guess
  /// mux overhead, authorize an output path or expand the staging quota.
  Future<VideoSaveStagingReservation> reserveUpTo(
    int bytes, {
    required int minimumBytes,
    required void Function() checkCurrent,
    Directory? stagingDirectory,
  }) => _writes.run(() async {
    _check();
    checkCurrent();
    if (bytes < 1 ||
        bytes > _maxInteger ||
        minimumBytes < 1 ||
        minimumBytes > bytes) {
      throw const VideoSaveStorageException('limit');
    }
    await _verifyStagingDirectory(stagingDirectory, checkCurrent);
    final cap = await _capacity(
      minimumBytes,
      checkCurrent,
      maximumBytes: bytes,
    );
    checkCurrent();
    final reservation = VideoSaveStagingReservation._(this, cap, checkCurrent);
    _reservations.add(reservation);
    return reservation;
  });

  Future<void> close() => _writes.run(() async {
    if (_closed) return;
    if (_reservations.isNotEmpty) {
      throw const VideoSaveStorageException('in_use');
    }
    _closed = true;
    _active.remove(_key);
  });
}

/// A single host execution's unconsumed allocation, never a filesystem handle.
class VideoSaveStagingReservation {
  VideoSaveStagingReservation._(this._budget, this.bytes, this._checkCurrent)
    : _remaining = bytes;
  final VideoSaveStagingBudget _budget;
  final void Function() _checkCurrent;

  /// Original allocation cap. Consumption and release never change this value.
  final int bytes;
  int _remaining;

  /// The host writer must flush at most [bytes] new payload bytes under this
  /// budget's private root. Reserve metadata/merge overhead separately. A failed
  /// write retains its allocation until release; no rollback deletes evidence.
  Future<void> write(int bytes, Future<void> Function() writer) =>
      _budget._writes.run(() async {
        _budget._check();
        _checkCurrent();
        if (!_budget._reservations.contains(this)) {
          throw const VideoSaveStorageException('released');
        }
        if (bytes < 1 || bytes > _remaining) {
          throw const VideoSaveStorageException('limit');
        }
        await _budget._capacity(0, _checkCurrent);
        _checkCurrent();
        await writer();
        _remaining -= bytes;
        _checkCurrent();
      });

  Future<void> release() => _budget._writes.run(() async {
    _budget._reservations.remove(this);
  });
}
