import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Container/profile admission checks, not a color transform implementation.
/// The bundled Skia/skcms codec performs ICC conversion with the original bytes.
abstract final class EditorIccProfile {
  static const maxBytes = 4 * 1024 * 1024;

  static Uint8List inflate(Uint8List compressed) {
    final output = _ProfileSink();
    final decoder = ZLibDecoder().startChunkedConversion(output);
    decoder.add(compressed);
    decoder.close();
    return output.bytes.takeBytes();
  }

  static void validate(Uint8List bytes, Set<String> colorSpaces) {
    Never invalid() => throw const FormatException('Invalid ICC profile');
    if (bytes.length < 132 || bytes.length > maxBytes) invalid();
    final data = ByteData.sublistView(bytes);
    String signature(int offset) => ascii.decode(
      Uint8List.sublistView(bytes, offset, offset + 4),
      allowInvalid: true,
    );
    if (data.getUint32(0) != bytes.length ||
        !{2, 4}.contains(bytes[8]) ||
        signature(36) != 'acsp' ||
        !{'scnr', 'mntr', 'prtr', 'spac'}.contains(signature(12)) ||
        !colorSpaces.contains(signature(16)) ||
        !{'XYZ ', 'Lab '}.contains(signature(20))) {
      invalid();
    }
    // Match the bundled skcms D50 admission range. Otherwise the codec can
    // discard the profile and successfully decode unconverted sample values.
    for (final component in const [0.9642, 1.0, 0.8249].indexed) {
      if ((data.getInt32(68 + component.$1 * 4) / 65536 - component.$2).abs() >
          0.01) {
        invalid();
      }
    }
    final count = data.getUint32(128);
    if (count == 0 || count > 4096 || 132 + 12 * count > bytes.length) {
      invalid();
    }
    final tags = <String, Uint8List>{};
    for (var i = 0; i < count; i++) {
      final entry = 132 + i * 12;
      final name = signature(entry);
      final offset = data.getUint32(entry + 4);
      final size = data.getUint32(entry + 8);
      if (tags.containsKey(name) ||
          offset < 132 + 12 * count ||
          offset % 4 != 0 ||
          size < 8 ||
          offset + size > bytes.length) {
        invalid();
      }
      tags[name] = Uint8List.sublistView(bytes, offset, offset + size);
    }
    // HDR CICP/gain-map profiles are outside this SDR, eight-bit editor.
    if (tags.containsKey('cicp') || tags.containsKey('hAGC')) invalid();
    final space = signature(16);
    final channels = space == 'CMYK'
        ? 4
        : space == 'GRAY'
        ? 1
        : 3;
    for (final entry in tags.entries) {
      if (entry.key.endsWith('TRC')) _curveEnd(entry.value, 0);
      if (entry.key.endsWith('XYZ') &&
          (entry.value.length < 20 || _type(entry.value) != 'XYZ ')) {
        invalid();
      }
      if (RegExp(r'^A2B[012]$').hasMatch(entry.key)) {
        _validateLut(entry.value, channels, 3, forward: true);
      }
      if (RegExp(r'^B2A[012]$').hasMatch(entry.key)) {
        _validateLut(entry.value, 3, channels, forward: false);
      }
    }
    final hasLut = tags.containsKey('A2B0') || tags.containsKey('A2B1');
    final hasMatrix = space == 'GRAY'
        ? tags.containsKey('kTRC') && signature(20) == 'XYZ '
        : space == 'RGB ' &&
              signature(20) == 'XYZ ' &&
              [
                'rXYZ',
                'gXYZ',
                'bXYZ',
                'rTRC',
                'gTRC',
                'bTRC',
              ].every(tags.containsKey);
    if (!hasLut && !hasMatrix) invalid();
  }

  static String _type(Uint8List bytes, [int offset = 0]) => ascii.decode(
    Uint8List.sublistView(bytes, offset, offset + 4),
    allowInvalid: true,
  );

  static Never _invalid() =>
      throw const FormatException('Invalid ICC transform');

  static int _curveEnd(Uint8List bytes, int offset) {
    if (offset < 0 || offset + 12 > bytes.length) _invalid();
    final data = ByteData.sublistView(bytes);
    final type = _type(bytes, offset);
    late final int end;
    if (type == 'curv') {
      final count = data.getUint32(offset + 8);
      end = offset + 12 + count * 2;
      if (count == 1 &&
          end <= bytes.length &&
          data.getUint16(offset + 12) == 0) {
        _invalid();
      }
    } else if (type == 'para') {
      final function = data.getUint16(offset + 8);
      if (function > 4) _invalid();
      end = offset + 12 + const [1, 3, 4, 5, 7][function] * 4;
      if (offset + 16 <= bytes.length && data.getInt32(offset + 12) <= 0) {
        _invalid();
      }
      if ((function == 1 || function == 2) &&
          offset + 20 <= bytes.length &&
          data.getInt32(offset + 16) == 0) {
        _invalid();
      }
    } else {
      _invalid();
    }
    if (end > bytes.length) _invalid();
    if (type == 'para') {
      final function = data.getUint16(offset + 8);
      if (function != 0) {
        final a = data.getInt32(offset + 16) / 65536;
        final b = data.getInt32(offset + 20) / 65536;
        if (a < 0) _invalid();
        if (function == 1 || function == 2) {
          if (a == 0 || -b / a < 0) _invalid();
        } else {
          final c = data.getInt32(offset + 24) / 65536;
          final d = data.getInt32(offset + 28) / 65536;
          if (c < 0 || d < 0 || a * d + b < 0) _invalid();
        }
      }
    }
    return end;
  }

  static void _validateLut(
    Uint8List bytes,
    int input,
    int output, {
    required bool forward,
  }) {
    if (bytes.length < 32 || bytes[8] != input || bytes[9] != output) {
      _invalid();
    }
    if (!forward && output != 3 && output != 4) _invalid();
    final type = _type(bytes);
    final data = ByteData.sublistView(bytes);
    if (type == 'mft1' || type == 'mft2') {
      final sixteen = type == 'mft2';
      if (bytes.length < (sixteen ? 52 : 48) || bytes[10] < 2) _invalid();
      final inEntries = sixteen ? data.getUint16(48) : 256;
      final outEntries = sixteen ? data.getUint16(50) : 256;
      if (inEntries < 2 ||
          outEntries < 2 ||
          inEntries > 4096 ||
          outEntries > 4096) {
        _invalid();
      }
      var grid = 1;
      for (var i = 0; i < input; i++) {
        grid *= bytes[10];
      }
      final samples = input * inEntries + grid * output + output * outEntries;
      if ((sixteen ? 52 : 48) + samples * (sixteen ? 2 : 1) > bytes.length) {
        _invalid();
      }
      return;
    }
    if (type != (forward ? 'mAB ' : 'mBA ')) _invalid();
    int part(int at) {
      final offset = data.getUint32(at);
      if (offset != 0 &&
          (offset < 32 || offset % 4 != 0 || offset >= bytes.length)) {
        _invalid();
      }
      return offset;
    }

    void curves(int offset, int count, {bool required = false}) {
      if (offset == 0) {
        if (required) _invalid();
        return;
      }
      for (var i = 0; i < count; i++) {
        offset = (_curveEnd(bytes, offset) + 3) & ~3;
      }
    }

    curves(part(12), forward ? output : input, required: true);
    final matrix = part(16);
    final matrixCurves = part(20), inputCurves = part(28), clut = part(24);
    if ((matrix == 0) != (matrixCurves == 0) ||
        (clut == 0) != (inputCurves == 0)) {
      _invalid();
    }
    if (matrix != 0 && matrix + 48 > bytes.length) _invalid();
    curves(matrixCurves, forward ? output : input);
    curves(inputCurves, forward ? input : output);
    if (clut == 0) {
      if (input != output) _invalid();
      return;
    }
    if (clut + 20 > bytes.length) _invalid();
    final precision = bytes[clut + 16];
    if (precision != 1 && precision != 2) _invalid();
    var samples = output;
    for (var i = 0; i < input; i++) {
      if (bytes[clut + i] < 2) _invalid();
      samples *= bytes[clut + i];
    }
    if (clut + 20 + samples * precision > bytes.length) _invalid();
  }
}

class _ProfileSink implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    if (bytes.length + data.length > EditorIccProfile.maxBytes) {
      throw const FormatException('ICC profile exceeds limit');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
