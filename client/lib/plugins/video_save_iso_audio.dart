// Descriptor/AAC field layouts adapted from Eyevinn/mp4ff mp4/descriptors.go
// and aac/aac.go at c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'video_save_iso_structure.dart';

/// Recognized decoder metadata, without packet, clear-media or saving authority.
class VideoSaveAacConfiguration {
  const VideoSaveAacConfiguration._(
    this.sampleRate,
    this.channels,
    this.samplesPerFrame,
    this.configurationSha256,
  );
  final int sampleRate, channels, samplesPerFrame;
  final String configurationSha256;
  String get codecs => 'mp4a.40.2';

  static VideoSaveAacConfiguration readEsds(Uint8List bytes) {
    if (bytes.length > 4096) _error('limit');
    if (bytes.length < 4 || ByteData.sublistView(bytes).getUint32(0) != 0) {
      _error('codec_structure');
    }
    final es = _Descriptor.read(bytes, 4, bytes.length, 3);
    if (es.end != bytes.length || es.end - es.start < 3) {
      _error('codec_structure');
    }
    if (bytes[es.start + 2] & 0xe0 != 0) _error('codec_unsupported');
    final decoder = _Descriptor.read(bytes, es.start + 3, es.end, 4);
    if (decoder.end - decoder.start < 15) _error('codec_structure');
    if (bytes[decoder.start] != 0x40 || bytes[decoder.start + 1] != 0x15) {
      _error('codec_unsupported');
    }
    final specific = _Descriptor.read(
      bytes,
      decoder.start + 13,
      decoder.end,
      5,
    );
    if (specific.end != decoder.end) _error('codec_unsupported');
    final sl = _Descriptor.read(bytes, decoder.end, es.end, 6);
    if (sl.end != es.end || sl.end - sl.start != 1 || bytes[sl.start] != 2) {
      _error('codec_unsupported');
    }
    final asc = Uint8List.sublistView(bytes, specific.start, specific.end);
    if (asc.length < 2 || asc.length > 64) _error('codec_structure');
    final bits = _AudioBits(asc);
    if (bits.read(5) != 2) _error('codec_unsupported');
    final frequency = bits.read(4);
    const frequencies = [
      96000,
      88200,
      64000,
      48000,
      44100,
      32000,
      24000,
      22050,
      16000,
      12000,
      11025,
      8000,
      7350,
    ];
    if (frequency >= frequencies.length) _error('codec_unsupported');
    final channels = bits.read(4);
    if (channels == 0 || channels > 7) _error('codec_unsupported');
    final samples = bits.read(1) == 0 ? 1024 : 960;
    if (bits.read(1) != 0 || bits.read(1) != 0) _error('codec_unsupported');
    if (bits.remaining >= 17) {
      // A backward-compatible extension can explicitly say SBR is absent.
      // Unknown extension words and active SBR need separate qualification.
      if (bits.read(11) != 0x2b7 || bits.read(5) != 5 || bits.read(1) != 0) {
        _error('codec_unsupported');
      }
    }
    while (bits.remaining > 0) {
      if (bits.read(1) != 0) _error('codec_unsupported');
    }
    return VideoSaveAacConfiguration._(
      frequencies[frequency],
      channels == 7 ? 8 : channels,
      samples,
      sha256.convert(asc).toString(),
    );
  }
}

Never _error(String code) => throw VideoSaveIsoException(code);

class _Descriptor {
  const _Descriptor(this.start, this.end);
  final int start, end;
  static _Descriptor read(Uint8List bytes, int offset, int end, int tag) {
    if (offset < 0 || offset >= end || end > bytes.length) {
      _error('codec_structure');
    }
    if (bytes[offset++] != tag) _error('codec_unsupported');
    var length = 0;
    for (var i = 0; i < 4; i++) {
      if (offset >= end) _error('codec_structure');
      final value = bytes[offset++];
      length = (length << 7) | (value & 0x7f);
      if (value & 0x80 == 0) {
        if (length > end - offset) _error('codec_structure');
        return _Descriptor(offset, offset + length);
      }
    }
    _error('codec_structure');
  }
}

class _AudioBits {
  _AudioBits(this.bytes);
  final Uint8List bytes;
  int position = 0;
  int get remaining => bytes.length * 8 - position;
  int read(int count) {
    if (count > remaining) _error('codec_structure');
    var value = 0;
    for (var i = 0; i < count; i++, position++) {
      value = (value << 1) | ((bytes[position ~/ 8] >> (7 - position % 8)) & 1);
    }
    return value;
  }
}
