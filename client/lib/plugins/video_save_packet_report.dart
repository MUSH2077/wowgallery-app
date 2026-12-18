import 'dart:typed_data';

/// Observed native packet metadata; no saving or clear-content authority.
class VideoSavePacket {
  const VideoSavePacket._(
    this.streamIndex,
    this.ptsTicks,
    this.dtsTicks,
    this.durationTicks,
    this.sizeBytes,
    this.positionBytes,
    this.flags,
    this.reportedPayloadSha256,
  );
  final int streamIndex, sizeBytes;
  final int? ptsTicks, dtsTicks, durationTicks, positionBytes;
  final String flags, reportedPayloadSha256;
  bool get isCorrupt => flags.endsWith('C');
  bool get isKeyFrame => flags.startsWith('K');
  bool get isDiscarded => flags[1] == 'D';
}

class VideoSavePacketException implements Exception {
  const VideoSavePacketException(this.code);
  final String code;
  @override
  String toString() => 'VideoSavePacketException($code)';
}

class VideoSavePacketReport {
  /// Fixed FFprobe flat output. Unselected child sections emit no text in this
  /// writer; an unexpected child field is refused rather than stripped.
  static Stream<VideoSavePacket> readFlat(
    Stream<List<int>> input, {
    required void Function() checkCurrent,
    required int maxPackets,
    required int maxBytes,
  }) async* {
    checkCurrent();
    if (maxPackets < 1 || maxPackets > 1048576) {
      throw const VideoSavePacketException('limit');
    }
    var index = 0;
    final fields = <String, String>{};
    await for (final line in readFlatLines(
      input,
      checkCurrent: checkCurrent,
      maxBytes: maxBytes,
    )) {
      final match = _flatPacket.firstMatch(line);
      if (match == null ||
          match[1] != '$index' ||
          !_keys.contains(match[2]) ||
          fields.containsKey(match[2])) {
        throw const VideoSavePacketException('packet_structure');
      }
      fields[match[2]!] = flatValue(match[3]!);
      if (fields.length == 8) {
        if (++index > maxPackets) {
          throw const VideoSavePacketException('limit');
        }
        final packet = _parse(
          'packet|${fields.entries.map((e) => '${e.key}=${e.value}').join('|')}',
        );
        fields.clear();
        checkCurrent();
        yield packet;
        checkCurrent();
      }
    }
    if (fields.isNotEmpty) {
      throw const VideoSavePacketException('packet_structure');
    }
    checkCurrent();
  }

  /// Host report parsing only: no escaped or user supplied strings are selected
  /// by the fixed producer. Preserve unknown values for the typed field parser.
  static String flatValue(String value) {
    if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
      value = value.substring(1, value.length - 1);
    }
    if (value.isEmpty || value.contains('"') || value.contains(r'\')) {
      throw const VideoSavePacketException('packet_structure');
    }
    return value;
  }

  static final _flatPacket = RegExp(
    r'^packets\.packet\.([0-9]{1,7})\.([a-z_]+)=(.+)$',
  );

  /// Shared framing for the two fixed native reports. A suspended consumer owns
  /// at most one 64 KiB chunk and a 256 byte line; budgets include newlines.
  static Stream<String> readFlatLines(
    Stream<List<int>> input, {
    required void Function() checkCurrent,
    required int maxBytes,
  }) async* {
    checkCurrent();
    if (maxBytes < 1 || maxBytes > _maxExactInteger) {
      throw const VideoSavePacketException('limit');
    }
    var received = 0;
    final line = <int>[];
    await for (final original in input) {
      checkCurrent();
      if (original.isEmpty ||
          original.length > 65536 ||
          original.length > maxBytes - received) {
        throw const VideoSavePacketException('limit');
      }
      final owned = Uint8List.fromList(original);
      received += owned.length;
      for (final byte in owned) {
        if (byte == 10) {
          if (line.isNotEmpty && line.last == 13) line.removeLast();
          if (line.isEmpty) {
            throw const VideoSavePacketException('packet_structure');
          }
          final text = String.fromCharCodes(line);
          line.clear();
          checkCurrent();
          yield text;
          checkCurrent();
        } else {
          if (byte != 13 && (byte < 32 || byte > 126)) {
            throw const VideoSavePacketException('packet_structure');
          }
          if (line.length >= 256) {
            throw const VideoSavePacketException('limit');
          }
          line.add(byte);
        }
      }
    }
    checkCurrent();
    if (line.isNotEmpty) {
      // Native completion must have flushed complete lines; a truncated report
      // cannot acquire positive packet coverage even if its last value parses.
      throw const VideoSavePacketException('packet_structure');
    }
  }

  static Stream<VideoSavePacket> read(
    Stream<List<int>> input, {
    required void Function() checkCurrent,
    required int maxPackets,
    required int maxBytes,
  }) async* {
    try {
      checkCurrent();
      if (maxPackets < 1 ||
          maxPackets > 16777216 ||
          maxBytes < 1 ||
          maxBytes > _maxExactInteger) {
        throw const VideoSavePacketException('limit');
      }
      var received = 0, count = 0;
      final line = <int>[];
      VideoSavePacket finishLine() {
        if (++count > maxPackets) throw const VideoSavePacketException('limit');
        if (line.isNotEmpty && line.last == 13) line.removeLast();
        final packet = _parse(String.fromCharCodes(line));
        line.clear();
        return packet;
      }

      await for (final original in input) {
        checkCurrent();
        if (original.isEmpty ||
            original.length > 64 * 1024 ||
            original.length > maxBytes - received) {
          throw const VideoSavePacketException('limit');
        }
        if (original.any(
          (byte) => byte != 10 && byte != 13 && (byte < 32 || byte > 126),
        )) {
          throw const VideoSavePacketException('packet_structure');
        }
        received += original.length;
        // Keep one bounded owned chunk while downstream awaits each packet.
        final bytes = Uint8List.fromList(original);
        for (final byte in bytes) {
          if (byte == 10) {
            if (line.isEmpty || line.length == 1 && line.single == 13) {
              line.clear();
              continue;
            }
            final packet = finishLine();
            checkCurrent();
            yield packet;
            checkCurrent();
          } else {
            if (line.length >= 512) {
              throw const VideoSavePacketException('limit');
            }
            line.add(byte);
          }
        }
      }
      checkCurrent();
      if (line.isNotEmpty) {
        final packet = finishLine();
        checkCurrent();
        yield packet;
        checkCurrent();
      }
    } catch (error) {
      checkCurrent();
      if (error is VideoSavePacketException) rethrow;
      if (error is Exception) {
        throw const VideoSavePacketException('unavailable');
      }
      rethrow;
    }
  }

  static const _maxExactInteger = 9007199254740991;
  static final _integer = RegExp(r'^-?(?:0|[1-9][0-9]{0,15})$');
  static final _hash = RegExp(r'^SHA256:[0-9a-fA-F]{64}$');
  static final _flags = RegExp(r'^[K_][D_][C_]$');
  static const _keys = {
    'stream_index',
    'pts',
    'dts',
    'duration',
    'size',
    'pos',
    'flags',
    'data_hash',
  };

  static VideoSavePacket _parse(String line) {
    final items = line.split('|');
    if (items.length != 9 || items.first != 'packet') {
      throw const VideoSavePacketException('packet_structure');
    }
    final values = <String, String>{};
    for (final item in items.skip(1)) {
      final split = item.indexOf('=');
      if (split <= 0) throw const VideoSavePacketException('packet_structure');
      final key = item.substring(0, split);
      if (!_keys.contains(key) || values.containsKey(key)) {
        throw const VideoSavePacketException('packet_structure');
      }
      values[key] = item.substring(split + 1);
    }
    int? number(String key, {bool optional = false, bool signed = false}) {
      final raw = values[key]!;
      if (optional && raw == 'N/A') return null;
      if (!_integer.hasMatch(raw)) {
        throw const VideoSavePacketException('packet_structure');
      }
      final value = int.tryParse(raw);
      if (value == null ||
          value.abs() > _maxExactInteger ||
          !signed && value < 0) {
        throw const VideoSavePacketException('packet_bounds');
      }
      return value;
    }

    final streamIndex = number('stream_index')!;
    if (streamIndex > 1024) {
      throw const VideoSavePacketException('packet_bounds');
    }
    final flags = values['flags']!, hash = values['data_hash']!;
    if (!_flags.hasMatch(flags) || !_hash.hasMatch(hash)) {
      throw const VideoSavePacketException('packet_structure');
    }
    return VideoSavePacket._(
      streamIndex,
      number('pts', optional: true, signed: true),
      number('dts', optional: true, signed: true),
      number('duration', optional: true),
      number('size')!,
      number('pos', optional: true),
      flags,
      hash.substring(7).toLowerCase(),
    );
  }
}
