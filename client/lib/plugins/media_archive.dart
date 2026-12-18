import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive.dart';

/// Validates the directory before any expansion. Nothing is extracted by name.
/// Used by animation frame playback and export.
class MediaArchive {
  MediaArchive(
    Uint8List bytes, {
    this.maxEntryBytes = 32 * 1024 * 1024,
    this.maxTotalBytes = 256 * 1024 * 1024,
  }) {
    try {
      _open(bytes);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('压缩包损坏或超过安全限额');
    }
  }
  final int maxEntryBytes, maxTotalBytes;
  final Map<String, ZipFileHeader> _entries = {};
  List<String> get entries => List.unmodifiable(_entries.keys);
  void _open(Uint8List bytes) {
    if (bytes.length < 22 || bytes.length > 80 * 1024 * 1024) _invalid();
    final data = ByteData.sublistView(bytes);
    var end = -1;
    for (var i = bytes.length - 22; i >= max(0, bytes.length - 65557); i--) {
      if (data.getUint32(i, Endian.little) == 0x06054b50 &&
          i + 22 + data.getUint16(i + 20, Endian.little) == bytes.length) {
        end = i;
        break;
      }
    }
    if (end < 0) _invalid();
    final count = data.getUint16(end + 10, Endian.little);
    final length = data.getUint32(end + 12, Endian.little);
    final offset = data.getUint32(end + 16, Endian.little);
    if (count > 2000 ||
        length > 2 * 1024 * 1024 ||
        offset + length > end ||
        data.getUint16(end + 4, Endian.little) != 0 ||
        data.getUint16(end + 6, Endian.little) != 0 ||
        data.getUint16(end + 8, Endian.little) != count ||
        (end >= 20 && data.getUint32(end - 20, Endian.little) == 0x07064b50)) {
      _invalid();
    }
    for (var i = end + 1; i + 4 <= bytes.length; i++) {
      if (data.getUint32(i, Endian.little) == 0x06054b50) _invalid();
    }
    final directory = ZipDirectory()..read(InputMemoryStream(bytes));
    if (directory.fileHeaders.length != count) _invalid();
    var total = 0;
    for (final header in directory.fileHeaders) {
      final file = header.file;
      if (file == null ||
          file.filename != header.filename ||
          (header.externalFileAttributes >> 16 & 0xf000) == 0xa000 ||
          file.flags & 1 != 0 ||
          ![0, 8].contains(header.compressionMethod) ||
          !_safeName(file.filename) ||
          _entries.containsKey(file.filename) ||
          file.uncompressedSize < 0 ||
          file.uncompressedSize > maxEntryBytes ||
          header.uncompressedSize != file.uncompressedSize ||
          header.crc32 != file.crc32) {
        _invalid();
      }
      total += file.uncompressedSize;
      if (total > maxTotalBytes) _invalid();
      if (!file.filename.endsWith('/')) _entries[file.filename] = header;
    }
  }

  static bool _safeName(String name) =>
      name.isNotEmpty &&
      name.length <= 1024 &&
      !name.startsWith('/') &&
      !name.contains('\\') &&
      !name.contains(':') &&
      !name.contains('\u0000') &&
      !name.split('/').any((p) => p == '..' || p == '.');
  Never _invalid() => throw const FormatException('压缩包损坏或超过安全限额');
  Uint8List read(String name, {int? maxBytes}) {
    final header = _entries[name];
    if (header == null) _invalid();
    final limit = min(maxBytes ?? maxEntryBytes, maxEntryBytes);
    if (header.file!.uncompressedSize > limit) _invalid();
    try {
      return readBoundedZipEntry(
        header.file!.getRawContent(),
        compressionMethod: header.compressionMethod,
        declaredLength: header.file!.uncompressedSize,
        crc32: header.crc32,
        maxBytes: limit,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      return _invalid();
    }
  }
}

/// Validates a ZIP payload after its directory and local header were checked.
Uint8List readBoundedZipEntry(
  Uint8List compressed, {
  required int compressionMethod,
  required int declaredLength,
  required int crc32,
  required int maxBytes,
}) {
  if (declaredLength < 0 ||
      declaredLength > maxBytes ||
      compressionMethod != 0 && compressionMethod != 8) {
    throw const FormatException('压缩包损坏或超过安全限额');
  }
  // A false directory size cannot expand beyond its declared output length.
  final sink = _BoundedArchiveBytes(declaredLength);
  if (compressionMethod == 8) {
    final decoder = ZLibCodec(raw: true).decoder.startChunkedConversion(sink);
    for (var offset = 0; offset < compressed.length; offset += 1024) {
      decoder.add(
        Uint8List.sublistView(
          compressed,
          offset,
          min(offset + 1024, compressed.length),
        ),
      );
    }
    decoder.close();
  } else {
    sink.add(compressed);
  }
  final content = sink.builder.takeBytes();
  if (content.length != declaredLength || getCrc32(content) != crc32) {
    throw const FormatException('压缩包损坏或超过安全限额');
  }
  return content;
}

class _BoundedArchiveBytes implements Sink<List<int>> {
  _BoundedArchiveBytes(this.limit);
  final int limit;
  final builder = BytesBuilder(copy: false);
  @override
  void add(List<int> bytes) {
    if (builder.length + bytes.length > limit) {
      throw const FormatException('压缩包损坏或超过安全限额');
    }
    builder.add(bytes);
  }

  @override
  void close() {}
}
