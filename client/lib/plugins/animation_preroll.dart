import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'animation_frames.dart';
import 'media_archive.dart';
import 'video_playback_trace.dart';

/// Opportunistic startup for a verified prefix while the normal archive is
/// downloading. Closing drops all pending work, never that normal transfer.
class AnimationPreroll {
  AnimationPreroll(this.names, {required this.onFrames, required this.trace});
  final List<String> names;
  final void Function(List<Uint8List>) onFrames;
  final VideoPlaybackTrace trace;

  static const tailLimit = 128 * 1024;
  static const prefixLimit = 4 * 1024 * 1024;
  static const archiveLimit = 80 * 1024 * 1024;
  static const _frameLimit = 60;
  final _waiting = BytesBuilder(copy: false);
  var _prefixBytes = 0;
  var _closed = false;
  SendPort? _worker;
  ReceivePort? _messages;
  Isolate? _isolate;
  void Function()? _checkCurrent;

  void guardPublication(void Function() checkCurrent) {
    _checkCurrent = checkCurrent;
  }

  void add(Uint8List chunk) {
    if (_closed || _prefixBytes == prefixLimit) return;
    final count = min(chunk.length, prefixLimit - _prefixBytes);
    final prefix = Uint8List.sublistView(chunk, 0, count);
    _prefixBytes += count;
    final worker = _worker;
    if (worker == null) {
      _waiting.add(prefix);
    } else {
      worker.send(TransferableTypedData.fromList([prefix]));
    }
  }

  Future<void> acceptTail(Uint8List tail, int archiveLength) =>
      _start(tail, archiveLength);

  /// This mode uses only bytes from the one authorized, complete response.
  Future<void> acceptSameResponse() => _start(null, 0);

  Future<void> _start(Uint8List? tail, int archiveLength) async {
    if (_closed) return;
    final mode = tail == null ? 'same_response' : 'tail_range';
    final messages = _messages = ReceivePort();
    messages.listen((message) {
      if (_closed) return;
      if (message is SendPort) {
        _worker = message;
        final waiting = _waiting.takeBytes();
        if (waiting.isNotEmpty) {
          message.send(TransferableTypedData.fromList([waiting]));
        }
      } else if (message is List<TransferableTypedData>) {
        try {
          _checkCurrent?.call();
        } catch (_) {
          close();
          return;
        }
        final frames = [
          for (final data in message) data.materialize().asUint8List(),
        ];
        trace.mark('preroll_frames', count: frames.length, kind: mode);
        onFrames(frames);
      } else {
        if (message is _PrefixFailure) {
          trace.mark('preroll_fallback', kind: message.name);
        }
        close();
      }
    });
    try {
      final isolate = await Isolate.spawn(
        _decodePrefix,
        (
          tail: tail == null ? null : TransferableTypedData.fromList([tail]),
          length: archiveLength,
          names: names.take(_frameLimit).toList(),
          messages: messages.sendPort,
        ),
        onError: messages.sendPort,
        onExit: messages.sendPort,
      );
      if (_closed) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } catch (_) {
      close();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _waiting.clear();
    _messages?.close();
    _isolate?.kill(priority: Isolate.immediate);
  }
}

void _decodePrefix(
  ({
    TransferableTypedData? tail,
    int length,
    List<String> names,
    SendPort messages,
  })
  request,
) {
  final inbox = ReceivePort();
  try {
    final tail = request.tail;
    final directory = tail == null
        ? null
        : _PrefixDirectory(tail.materialize().asUint8List(), request.length);
    final entries = directory == null
        ? null
        : [for (final name in request.names) directory.entries[name]];
    if (request.names.length < 2 ||
        entries?.any((entry) => entry == null) == true ||
        directory == null &&
            request.names.toSet().length != request.names.length) {
      inbox.close();
      return;
    }
    final bytes = Uint8List(
      min(
        AnimationPreroll.prefixLimit,
        directory?.offset ?? AnimationPreroll.prefixLimit,
      ),
    );
    final data = ByteData.sublistView(bytes);
    var length = 0, next = 0, localOffset = 0, totalBytes = 0, totalPixels = 0;
    final first = <TransferableTypedData>[];

    inbox.listen((message) {
      try {
        final chunk = (message as TransferableTypedData)
            .materialize()
            .asUint8List();
        final count = min(bytes.length - length, chunk.length);
        bytes.setRange(length, length + count, chunk);
        length += count;
        final ready = <TransferableTypedData>[];
        while (next < request.names.length) {
          final indexed = entries?[next];
          final start = indexed?.offset ?? localOffset;
          if (start + 30 > length) break;
          if (data.getUint32(start, Endian.little) != 0x04034b50) {
            _invalid(_PrefixFailure.localHeader);
          }
          final entry =
              indexed ??
              _localEntry(data, start, bytes.length, request.names[next]);
          if (data.getUint16(start + 6, Endian.little) != entry.flags ||
              data.getUint16(start + 8, Endian.little) != entry.method) {
            _invalid();
          }
          final nameLength = data.getUint16(start + 26, Endian.little);
          final extraLength = data.getUint16(start + 28, Endian.little);
          if (indexed == null &&
              (nameLength == 0 || nameLength > 1024 || extraLength > 4096)) {
            _invalid(_PrefixFailure.localHeader);
          }
          final content = start + 30 + nameLength + extraLength;
          final end = content + entry.compressed;
          if (end > entry.boundary) _invalid(_PrefixFailure.prefixLimit);
          if (end > length) break;
          if (entry.name !=
              utf8.decode(
                Uint8List.sublistView(
                  bytes,
                  start + 30,
                  start + 30 + nameLength,
                ),
              )) {
            _invalid(_PrefixFailure.localOrder);
          }
          if (indexed == null) {
            _checkLocalExtra(data, content - extraLength, content);
          }
          if (entry.flags & 8 == 0) {
            if (data.getUint32(start + 14, Endian.little) != entry.crc ||
                data.getUint32(start + 18, Endian.little) != entry.compressed ||
                data.getUint32(start + 22, Endian.little) !=
                    entry.uncompressed) {
              _invalid();
            }
          } else {
            if (end + 12 > entry.boundary) _invalid();
            if (end + 12 > length) break;
            final hasSignature =
                data.getUint32(end, Endian.little) == 0x08074b50;
            final descriptor = hasSignature ? end + 4 : end;
            if (descriptor + 12 > entry.boundary) _invalid();
            if (descriptor + 12 > length) break;
            if (data.getUint32(descriptor, Endian.little) != entry.crc ||
                data.getUint32(descriptor + 4, Endian.little) !=
                    entry.compressed ||
                data.getUint32(descriptor + 8, Endian.little) !=
                    entry.uncompressed) {
              _invalid();
            }
          }
          final Uint8List frame;
          try {
            frame = readBoundedZipEntry(
              Uint8List.sublistView(bytes, content, end),
              compressionMethod: entry.method,
              declaredLength: entry.uncompressed,
              crc32: entry.crc,
              maxBytes: min(8 * 1024 * 1024 - totalBytes, 32 * 1024 * 1024),
            );
            totalBytes += frame.length;
            totalPixels += animationFramePixels(frame);
          } on FormatException {
            _invalid(_PrefixFailure.framePayload);
          }
          if (totalPixels > 32000000) _invalid();
          final transfer = TransferableTypedData.fromList([frame]);
          localOffset = end;
          next++;
          // A one-frame poster does not count as animation startup.
          if (next == 1) {
            first.add(transfer);
          } else {
            ready.addAll(first);
            first.clear();
            ready.add(transfer);
            if (next == 2 || ready.length == 6) {
              request.messages.send(ready);
              ready.clear();
            }
          }
        }
        if (ready.isNotEmpty) request.messages.send(ready);
        if (next == request.names.length || length == bytes.length) {
          inbox.close();
        }
      } on _PrefixFailure catch (reason) {
        request.messages.send(reason);
        inbox.close();
      } catch (_) {
        inbox.close();
      }
    });
    request.messages.send(inbox.sendPort);
  } on _PrefixFailure catch (reason) {
    request.messages.send(reason);
    inbox.close();
  } catch (_) {
    inbox.close();
  }
}

_PrefixEntry _localEntry(ByteData data, int start, int boundary, String name) {
  final flags = data.getUint16(start + 6, Endian.little);
  final method = data.getUint16(start + 8, Endian.little);
  if (flags & 8 != 0) _invalid(_PrefixFailure.dataDescriptor);
  // The local header alone can prove sizes for STORE/DEFLATE without
  // encryption, patched data, or ZIP64. Bit 11 only changes name encoding.
  final allowedFlags = method == 8 ? 0x806 : 0x800;
  if (flags & ~allowedFlags != 0 ||
      (method != 0 && method != 8) ||
      data.getUint16(start + 4, Endian.little) > 20 ||
      !_safeEntryName(name)) {
    _invalid(_PrefixFailure.localHeader);
  }
  final compressed = data.getUint32(start + 18, Endian.little);
  final uncompressed = data.getUint32(start + 22, Endian.little);
  if (compressed == 0 ||
      uncompressed == 0 ||
      (method == 0 && compressed != uncompressed)) {
    _invalid(_PrefixFailure.localHeader);
  }
  return _PrefixEntry(
    name,
    start,
    flags,
    method,
    data.getUint32(start + 14, Endian.little),
    compressed,
    uncompressed,
  )..boundary = boundary;
}

void _checkLocalExtra(ByteData data, int offset, int end) {
  while (offset < end) {
    if (end - offset < 4) _invalid(_PrefixFailure.localHeader);
    final kind = data.getUint16(offset, Endian.little);
    final length = data.getUint16(offset + 2, Endian.little);
    // Extended timestamp and Unix owner records do not redefine file data.
    if (kind != 0x5455 && kind != 0x7875) _invalid(_PrefixFailure.localHeader);
    offset += 4 + length;
  }
  if (offset != end) _invalid(_PrefixFailure.localHeader);
}

bool _safeEntryName(String name) =>
    name.isNotEmpty &&
    name.length <= 1024 &&
    !name.startsWith('/') &&
    !name.endsWith('/') &&
    !name.contains(String.fromCharCode(92)) &&
    !name.contains(':') &&
    !name.contains(String.fromCharCode(0)) &&
    !name.split('/').any((part) => part == '.' || part == '..');

class _PrefixEntry {
  _PrefixEntry(
    this.name,
    this.offset,
    this.flags,
    this.method,
    this.crc,
    this.compressed,
    this.uncompressed,
  );
  final String name;
  final int offset, flags, method, crc, compressed, uncompressed;
  late final int boundary;
}

/// Treat the suffix as an index only. Do not extract paths or copy the archive
/// into a second sparse, archive-sized buffer.
class _PrefixDirectory {
  _PrefixDirectory(Uint8List tail, int length) {
    if (tail.length < 22 ||
        tail.length > length ||
        length > AnimationPreroll.archiveLimit) {
      _invalid();
    }
    final data = ByteData.sublistView(tail);
    int uint32(int index) => data.getUint32(index, Endian.little);
    int uint16(int index) => data.getUint16(index, Endian.little);
    final tailOffset = length - tail.length;
    final end = tail.length - 22;
    // Standard single-disk ZIP without comments or ZIP64. The full reader
    // remains responsible for archives that cannot use the fast path.
    if (uint32(end) != 0x06054b50 ||
        uint16(end + 20) != 0 ||
        uint16(end + 4) != 0 ||
        uint16(end + 6) != 0 ||
        (end >= 20 && uint32(end - 20) == 0x07064b50)) {
      _invalid();
    }
    final count = uint16(end + 10);
    final size = uint32(end + 12);
    offset = uint32(end + 16);
    var cursor = offset - tailOffset;
    if (count == 0 ||
        count > 2000 ||
        uint16(end + 8) != count ||
        cursor < 0 ||
        cursor + size != end) {
      _invalid();
    }
    var total = 0;
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > end || uint32(cursor) != 0x02014b50) _invalid();
      final flags = uint16(cursor + 8), method = uint16(cursor + 10);
      final nameLength = uint16(cursor + 28);
      final following =
          cursor + 46 + nameLength + uint16(cursor + 30) + uint16(cursor + 32);
      final local = uint32(cursor + 42);
      final compressed = uint32(cursor + 20),
          uncompressed = uint32(cursor + 24);
      total += uncompressed;
      if (following > end ||
          nameLength == 0 ||
          nameLength > 1024 ||
          uint16(cursor + 34) != 0 ||
          flags & 1 != 0 ||
          (uint32(cursor + 38) >> 16 & 0xf000) == 0xa000 ||
          (method != 0 && method != 8) ||
          local + 30 + compressed > offset ||
          uncompressed > 32 * 1024 * 1024 ||
          total > 160 * 1024 * 1024) {
        _invalid();
      }
      final name = utf8.decode(
        Uint8List.sublistView(tail, cursor + 46, cursor + 46 + nameLength),
      );
      if (name.startsWith('/') ||
          name.contains(String.fromCharCode(92)) ||
          name.contains(':') ||
          name.contains('\u0000') ||
          name.split('/').any((part) => part == '.' || part == '..') ||
          entries.containsKey(name)) {
        _invalid();
      }
      entries[name] = _PrefixEntry(
        name,
        local,
        flags,
        method,
        uint32(cursor + 16),
        compressed,
        uncompressed,
      );
      cursor = following;
    }
    if (cursor != end) _invalid();
    final sorted = entries.values.toList()
      ..sort((a, b) => a.offset.compareTo(b.offset));
    for (var i = 0; i < sorted.length; i++) {
      final entry = sorted[i];
      entry.boundary = i + 1 < sorted.length ? sorted[i + 1].offset : offset;
      if (entry.offset + 30 + entry.compressed > entry.boundary) _invalid();
    }
  }
  late final int offset;
  final entries = <String, _PrefixEntry>{};
}

enum _PrefixFailure {
  archive,
  localHeader,
  localOrder,
  dataDescriptor,
  prefixLimit,
  framePayload,
}

Never _invalid([_PrefixFailure reason = _PrefixFailure.archive]) =>
    throw reason;
