import 'dart:typed_data';

import 'package:iso_base_media/iso_base_media.dart';
import 'package:random_access_source/random_access_source.dart';

import '../core/local_write_queue.dart';

class VideoSaveIsoException implements Exception {
  const VideoSaveIsoException(this.code);
  final String code;
  @override
  String toString() => 'VideoSaveIsoException($code)';
}

/// Structural metadata only; no complete-saving or clear-media authority.
class VideoSaveIsoBox {
  const VideoSaveIsoBox(
    this.type,
    this.headerOffset,
    this.boxSize,
    this.dataOffset,
  );
  final String type;
  final int headerOffset, boxSize, dataOffset;
}

class VideoSaveIsoBoxReader {
  VideoSaveIsoBoxReader._(
    this._source,
    this._checkCurrent,
    this.length,
    this._maxBoxes,
    this._maxFieldBytes,
  );
  final RandomAccessSource _source;
  final void Function() _checkCurrent;
  final int length, _maxBoxes, _maxFieldBytes;
  final _reads = LocalWriteQueue();
  final _owned = Expando<bool>();
  int _boxes = 0;
  int _fieldBytes = 0;
  bool _failed = false;

  static Future<VideoSaveIsoBoxReader> open(
    RandomAccessSource source, {
    required void Function() checkCurrent,
    int maxBoxes = 65536,
    int maxFieldBytes = 16 * 1024 * 1024,
  }) async {
    checkCurrent();
    if (maxBoxes < 1 ||
        maxBoxes > 65536 ||
        maxFieldBytes < 1 ||
        maxFieldBytes > 16 * 1024 * 1024) {
      throw const VideoSaveIsoException('limit');
    }
    final length = await source.length();
    checkCurrent();
    if (length <= 0 || length > 9007199254740991) {
      throw const VideoSaveIsoException('bounds');
    }
    return VideoSaveIsoBoxReader._(
      source,
      checkCurrent,
      length,
      maxBoxes,
      maxFieldBytes,
    );
  }

  void _check() {
    if (_failed) throw const VideoSaveIsoException('closed');
    _checkCurrent();
  }

  /// Rechecks this reader's lifetime around caller-owned asynchronous work.
  void checkCurrent() => _check();

  /// Rechecks the original length and currentness, without asserting that
  /// same-length bytes are immutable. The caller owns object binding/sealing.
  Future<void> verifyLength() => _run(_checkLength);

  Future<void> _checkLength() async {
    _check();
    final actual = await _source.length();
    _check();
    if (actual != length) throw const VideoSaveIsoException('changed');
  }

  Future<T> _run<T>(Future<T> Function() action) => _reads.run(() async {
    try {
      _check();
      final value = await action();
      _check();
      return value;
    } catch (error) {
      _failed = true;
      _checkCurrent();
      if (error is VideoSaveIsoException) rethrow;
      if (error is Exception) {
        // Package/parser and IO exceptions can carry input-derived text or paths.
        throw const VideoSaveIsoException('malformed');
      }
      rethrow;
    }
  });

  /// Reads child headers inside a parent produced by this reader, optionally
  /// skipping its bounded fixed fields. Copied or foreign metadata is refused.
  Future<List<VideoSaveIsoBox>> childrenOf(
    VideoSaveIsoBox box, {
    int offset = 0,
  }) async {
    _check();
    if (_owned[box] != true) throw const VideoSaveIsoException('foreign');
    final size = box.headerOffset + box.boxSize - box.dataOffset;
    if (offset < 0 || offset > size) {
      throw const VideoSaveIsoException('bounds');
    }
    return children(
      start: box.dataOffset + offset,
      end: box.headerOffset + box.boxSize,
    );
  }

  /// Reads one bounded container's headers, without reading its media payload.
  /// The caller owns the source lifetime. This is not a semantic MP4 validator.
  Future<List<VideoSaveIsoBox>> children({
    required int start,
    required int end,
  }) => _run(() async {
    await _checkLength();
    if (start < 0 || end < start || end > length) {
      throw const VideoSaveIsoException('bounds');
    }
    final parent = ISOBox(false, end - start, '', start, start, null);
    final input = _IsoWindow(_source, start, end, _check);
    final boxes = <VideoSaveIsoBox>[];
    for (var cursor = start; cursor < end;) {
      _check();
      if (_boxes++ >= _maxBoxes) {
        throw const VideoSaveIsoException('limit');
      }
      final box = await parent.nextChild(
        input,
        isFullBoxCallback: (_) => false,
      );
      // RandomAccessSource.trySeek intentionally returns false on errors.
      // A null child before the exact parent end is never successful EOF;
      // recheck revocation before classifying a failed seek as malformed.
      _check();
      if (box == null ||
          box.headerOffset != cursor ||
          !{8, 16}.contains(box.headerSize) ||
          box.boxSize < box.headerSize ||
          box.headerOffset + box.boxSize > end) {
        throw const VideoSaveIsoException('malformed');
      }
      final next = box.headerOffset + box.boxSize;
      if (await input.position() != next) {
        throw const VideoSaveIsoException('malformed');
      }
      _check();
      final parsed = VideoSaveIsoBox(
        box.type,
        box.headerOffset,
        box.boxSize,
        box.dataOffset,
      );
      _owned[parsed] = true;
      boxes.add(parsed);
      cursor = next;
    }
    await _checkLength();
    return List.unmodifiable(boxes);
  });

  /// Reads a bounded field from a box produced by this reader. Metadata bytes
  /// are owned copies; they do not authorize full-media reads or publication.
  Future<Uint8List> fields(
    VideoSaveIsoBox box, {
    required int offset,
    required int count,
  }) async {
    _check();
    if (_owned[box] != true) throw const VideoSaveIsoException('foreign');
    return _run(() async {
      await _checkLength();
      final size = box.headerOffset + box.boxSize - box.dataOffset;
      if (offset < 0 || offset > size || count < 0 || count > size - offset) {
        throw const VideoSaveIsoException('bounds');
      }
      if (count > 64 * 1024 || _fieldBytes + count > _maxFieldBytes) {
        throw const VideoSaveIsoException('limit');
      }
      _fieldBytes += count;
      final input = _IsoWindow(
        _source,
        box.dataOffset,
        box.headerOffset + box.boxSize,
        _check,
        maxReadBytes: 64 * 1024,
      );
      await input.mustSeek(box.dataOffset + offset);
      _check();
      final bytes = await input.read(count);
      await _checkLength();
      return Uint8List.fromList(bytes);
    });
  }
}

/// Allows only bounded reads and seeks inside one known parent extent.
/// No unbounded read or delegated close is available to the package parser.
class _IsoWindow extends RandomAccessSource {
  _IsoWindow(
    this.source,
    this.start,
    this.end,
    this.checkCurrent, {
    this.maxReadBytes = 32,
  });
  final RandomAccessSource source;
  final int start, end, maxReadBytes;
  final void Function() checkCurrent;

  @override
  Future<int> length() async {
    checkCurrent();
    return end;
  }

  @override
  Future<int> position() async {
    checkCurrent();
    final value = await source.position();
    checkCurrent();
    if (value < start || value > end) {
      throw const VideoSaveIsoException('bounds');
    }
    return value;
  }

  @override
  Future<void> seekCore(int value) async {
    checkCurrent();
    if (value < start || value > end) {
      throw const VideoSaveIsoException('bounds');
    }
    await source.mustSeek(value);
    checkCurrent();
  }

  @override
  Future<Uint8List> read(int count) async {
    final cursor = await position();
    if (count < 0 || count > maxReadBytes || cursor + count > end) {
      throw const VideoSaveIsoException('bounds');
    }
    final bytes = await source.read(count);
    checkCurrent();
    if (bytes.length != count) {
      throw const VideoSaveIsoException('malformed');
    }
    return bytes;
  }

  @override
  Future<int> readByte() async => (await read(1)).single;

  @override
  Future<int> readInto(List<int> buffer, int offset, int count) async {
    final bytes = await read(count);
    buffer.setRange(offset, offset + bytes.length, bytes);
    return bytes.length;
  }

  @override
  Future<Uint8List> readToEnd() async {
    checkCurrent();
    throw const VideoSaveIsoException('limit');
  }

  @override
  Future<void> close() async {}
}
