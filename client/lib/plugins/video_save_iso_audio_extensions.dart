// dfLa / dec3 field layouts adapted from Eyevinn/mp4ff at
// c32854b13def1229dbc1449b9b40d0341d8d022e (MIT).
// Copyright (c) 2019-2022 Edgeware AB, 2023- Eyevinn Technology AB.
// Copyright (c) 2015 Jean-François Bustarret.
// See docs/third_party/mp4ff_audio_extensions.md for sources and restrictions.
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'video_save_iso_structure.dart';

/// Declarations only. No frame validation, PCM checksum verification, saving
/// permission, encryption, full-duration or device-support authority.
class VideoSaveIsoFlacConfiguration {
  const VideoSaveIsoFlacConfiguration._({
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.minimumBlockSamples,
    required this.maximumBlockSamples,
    required this.minimumFrameBytes,
    required this.maximumFrameBytes,
    required this.totalSamples,
    required this.pcmMd5,
    required this.configurationSha256,
    required this.streamInfoSha256,
  });
  final int sampleRate, channels, bitsPerSample;
  final int minimumBlockSamples, maximumBlockSamples;
  final int? minimumFrameBytes, maximumFrameBytes, totalSamples;
  final String? pcmMd5;

  /// SHA-256 of the exact dfLa payload, including version/flags and block header.
  final String configurationSha256;

  /// SHA-256 of the 34-byte STREAMINFO data only, without a metadata header.
  final String streamInfoSha256;

  /// Expected FFmpeg MOV-demuxer extradata shape. This is not an observation of
  /// the current native report; the caller must independently compare it.
  String get nativeExtradataSha256 => streamInfoSha256;
}

/// One independently declared presentation and its dependent substream map.
/// These fields do not enumerate actual decoded channels or JOC objects.
class VideoSaveIsoEac3Substream {
  const VideoSaveIsoEac3Substream._({
    required this.sampleRateCode,
    required this.bitstreamId,
    required this.associatedService,
    required this.bitstreamMode,
    required this.audioCodingMode,
    required this.lfePresent,
    required this.dependentSubstreamCount,
    required this.channelLocationMask,
  });
  final int sampleRateCode, bitstreamId, bitstreamMode, audioCodingMode;
  final bool associatedService, lfePresent;
  final int dependentSubstreamCount, channelLocationMask;
  int get sampleRate => const [48000, 44100, 32000][sampleRateCode];
  int get baseChannelCount =>
      const [2, 1, 2, 3, 3, 4, 4, 5][audioCodingMode] + (lfePresent ? 1 : 0);

  /// Declared channel locations for this presentation, not all presentations
  /// summed together, not JOC object count and not native/device channel proof.
  int get bedChannelCount {
    const base = [
      ['L', 'R'],
      ['C'],
      ['L', 'R'],
      ['L', 'C', 'R'],
      ['L', 'R', 'Cs'],
      ['L', 'C', 'R', 'Cs'],
      ['L', 'R', 'Ls', 'Rs'],
      ['L', 'C', 'R', 'Ls', 'Rs'],
    ];
    const additional = [
      ['Lc', 'Rc'],
      ['Lrs', 'Rrs'],
      ['Cs'],
      ['Ts'],
      ['Lsd', 'Rsd'],
      ['Lw', 'Rw'],
      ['Lvh', 'Rvh'],
      ['Cvh'],
      ['LFE2'],
    ];
    final locations = <String>{...base[audioCodingMode], if (lfePresent) 'LFE'};
    for (var i = 0; i < additional.length; i++) {
      if (channelLocationMask & (1 << i) != 0) locations.addAll(additional[i]);
    }
    return locations.length;
  }
}

/// Declarations only; EAC3/JOC signalling does not prove clear complete media,
/// an Atmos renderer or bitstream object metadata preservation after muxing.
class VideoSaveIsoEac3Configuration {
  const VideoSaveIsoEac3Configuration._({
    required this.dataRateKbps,
    required this.substreams,
    required this.jocExtensionPresent,
    required this.jocComplexity,
    required this.configurationSha256,
  });
  final int dataRateKbps;
  final List<VideoSaveIsoEac3Substream> substreams;
  final bool jocExtensionPresent;
  final int? jocComplexity;

  /// Exact dec3 payload. FFmpeg's MOV demuxer does not carry it as extradata;
  /// this hash must not be substituted for a native extradata hash.
  final String configurationSha256;
  int get sampleRate => substreams.first.sampleRate;

  /// asvc on independent substream zero needs a main service in another track.
  /// The complete-save flow must reject unresolved external mixing dependencies.
  bool get requiresExternalMixing => substreams.first.associatedService;
}

class VideoSaveIsoAudioExtensions {
  static Future<VideoSaveIsoEac3Configuration> readEac3(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
  ) async {
    // 2-byte prefix + at most eight 4-byte independent entries + known JOC pair.
    final payload = await _payload(
      reader,
      box,
      'dec3',
      minimum: 5,
      maximum: 36,
    );
    final bits = _AudioBits(payload);
    final dataRateKbps = bits.read(13), independentCount = bits.read(3) + 1;
    if (dataRateKbps == 0) {
      throw const VideoSaveIsoException('audio_configuration_invalid');
    }
    final substreams = <VideoSaveIsoEac3Substream>[];
    for (var i = 0; i < independentCount; i++) {
      final sampleRateCode = bits.read(2), bitstreamId = bits.read(5);
      final reservedOne = bits.read(1), associatedService = bits.read(1) == 1;
      final bitstreamMode = bits.read(3), audioCodingMode = bits.read(3);
      final lfePresent = bits.read(1) == 1, reservedThree = bits.read(3);
      final dependentCount = bits.read(4);
      if (sampleRateCode == 3 ||
          bitstreamId != 16 ||
          reservedOne != 0 ||
          reservedThree != 0) {
        throw const VideoSaveIsoException('audio_configuration_unsupported');
      }
      if (dependentCount > 8) {
        throw const VideoSaveIsoException('audio_configuration_invalid');
      }
      final channelLocationMask = dependentCount == 0 ? 0 : bits.read(9);
      if (dependentCount == 0 && bits.read(1) != 0) {
        throw const VideoSaveIsoException('audio_configuration_unsupported');
      }
      if (i > 0 && sampleRateCode != substreams.first.sampleRateCode) {
        throw const VideoSaveIsoException('audio_configuration_invalid');
      }
      substreams.add(
        VideoSaveIsoEac3Substream._(
          sampleRateCode: sampleRateCode,
          bitstreamId: bitstreamId,
          associatedService: associatedService,
          bitstreamMode: bitstreamMode,
          audioCodingMode: audioCodingMode,
          lfePresent: lfePresent,
          dependentSubstreamCount: dependentCount,
          channelLocationMask: channelLocationMask,
        ),
      );
    }
    var jocExtensionPresent = false;
    int? jocComplexity;
    if (bits.remaining != 0) {
      if (bits.remaining != 16 || bits.read(7) != 0) {
        throw const VideoSaveIsoException('audio_configuration_unsupported');
      }
      jocExtensionPresent = bits.read(1) == 1;
      final complexity = bits.read(8);
      if (jocExtensionPresent
          ? complexity < 1 || complexity > 16
          : complexity != 0) {
        throw const VideoSaveIsoException('audio_configuration_unsupported');
      }
      if (jocExtensionPresent) jocComplexity = complexity;
    }
    reader.checkCurrent();
    return VideoSaveIsoEac3Configuration._(
      dataRateKbps: dataRateKbps,
      substreams: List.unmodifiable(substreams),
      jocExtensionPresent: jocExtensionPresent,
      jocComplexity: jocComplexity,
      configurationSha256: sha256.convert(payload).toString(),
    );
  }

  static Future<VideoSaveIsoFlacConfiguration> readFlac(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
  ) async {
    final payload = await _payload(
      reader,
      box,
      'dfLa',
      minimum: 42,
      maximum: 42,
    );
    final bytes = ByteData.sublistView(payload);
    if (bytes.getUint32(0) != 0 ||
        payload[4] != 0x80 ||
        bytes.getUint32(4) & 0xffffff != 34) {
      throw const VideoSaveIsoException('audio_configuration_unsupported');
    }
    final minimumBlockSamples = bytes.getUint16(8);
    final maximumBlockSamples = bytes.getUint16(10);
    int frameBytes(int at) =>
        payload[at] * 65536 + payload[at + 1] * 256 + payload[at + 2];
    final minimumFrameBytes = frameBytes(12),
        maximumFrameBytes = frameBytes(15);
    final bits = _AudioBits(Uint8List.sublistView(payload, 18, 26));
    final sampleRate = bits.read(20), channels = bits.read(3) + 1;
    final bitsPerSample = bits.read(5) + 1, totalSamples = bits.read(36);
    if (minimumBlockSamples < 16 ||
        maximumBlockSamples < minimumBlockSamples ||
        sampleRate == 0 ||
        bitsPerSample < 4 ||
        minimumFrameBytes != 0 &&
            maximumFrameBytes != 0 &&
            minimumFrameBytes > maximumFrameBytes) {
      throw const VideoSaveIsoException('audio_configuration_invalid');
    }
    final md5Bytes = Uint8List.sublistView(payload, 26, 42);
    reader.checkCurrent();
    return VideoSaveIsoFlacConfiguration._(
      sampleRate: sampleRate,
      channels: channels,
      bitsPerSample: bitsPerSample,
      minimumBlockSamples: minimumBlockSamples,
      maximumBlockSamples: maximumBlockSamples,
      minimumFrameBytes: minimumFrameBytes == 0 ? null : minimumFrameBytes,
      maximumFrameBytes: maximumFrameBytes == 0 ? null : maximumFrameBytes,
      totalSamples: totalSamples == 0 ? null : totalSamples,
      pcmMd5: md5Bytes.every((byte) => byte == 0)
          ? null
          : md5Bytes
                .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
                .join(),
      configurationSha256: sha256.convert(payload).toString(),
      streamInfoSha256: sha256
          .convert(Uint8List.sublistView(payload, 8))
          .toString(),
    );
  }

  static Future<Uint8List> _payload(
    VideoSaveIsoBoxReader reader,
    VideoSaveIsoBox box,
    String type, {
    required int minimum,
    required int maximum,
  }) async {
    reader.checkCurrent();
    if (box.type != type) {
      throw const VideoSaveIsoException('audio_configuration_type');
    }
    final length = box.headerOffset + box.boxSize - box.dataOffset;
    if (length < minimum) {
      throw const VideoSaveIsoException('audio_configuration_invalid');
    }
    if (length > maximum) {
      throw const VideoSaveIsoException('audio_configuration_unsupported');
    }
    final result = await reader.fields(box, offset: 0, count: length);
    reader.checkCurrent();
    return result;
  }
}

class _AudioBits {
  _AudioBits(this.bytes);
  final Uint8List bytes;
  int _offset = 0;
  int get remaining => bytes.length * 8 - _offset;
  int read(int count) {
    if (count < 0 || count > 36 || count > remaining) {
      throw const VideoSaveIsoException('audio_configuration_invalid');
    }
    var value = 0;
    for (var i = 0; i < count; i++, _offset++) {
      value = value * 2 + ((bytes[_offset ~/ 8] >> (7 - _offset % 8)) & 1);
    }
    return value;
  }
}
